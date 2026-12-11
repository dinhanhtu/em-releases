#!/usr/bin/env bash
# em installer
# Downloads the correct pre-built Rust binary and places it on $PATH.
# Sources, first match wins:
#   EM_BASE_URL (+ EM_INSTALL_TOKEN)  an `em master` reached e.g. via Cloudflare tunnel
#   GITLAB_TOKEN                      private GitLab package registry (eath-mind)
#   (default)                         GitHub Releases
# Usage: curl -fsSL https://raw.githubusercontent.com/dinhanhtu/em-releases/main/install.sh | bash

set -euo pipefail

REPO="dinhanhtu/em-releases"
GITLAB_HOST="https://gitlab.vinova.sg"
GITLAB_PROJECT="vinova%2Fproject-bedrock-aws%2Feath-mind"
BINARY="em"
IS_WINDOWS=false

# ---- Detect OS ---------------------------------------------------------------
OS="$(uname -s)"
ARCH="$(uname -m)"

case "$OS" in
Linux*)
    # Detect musl vs glibc
    if ldd --version 2>&1 | grep -qi musl; then
        LIBC="musl"
    else
        LIBC="glibc"
    fi
    case "$ARCH" in
    x86_64)
        if [ "$LIBC" = "musl" ]; then
            ASSET="em-linux-musl-x64.tar.gz"
        else
            ASSET="em-linux-x64.tar.gz"
        fi
        ;;
    aarch64 | arm64)
        ASSET="em-linux-arm64.tar.gz"
        ;;
    *)
        echo "Unsupported Linux architecture: $ARCH" >&2
        exit 1
        ;;
    esac
    ;;
Darwin*)
    case "$ARCH" in
    arm64) ASSET="em-macos-arm64.tar.gz" ;;
    x86_64) ASSET="em-macos-x64.tar.gz" ;;
    *)
        echo "Unsupported macOS architecture: $ARCH" >&2
        exit 1
        ;;
    esac
    ;;
MINGW* | MSYS* | CYGWIN* | Windows*)
    ASSET="em-windows-x64.zip"
    BINARY="em.exe"
    IS_WINDOWS=true
    ;;
*)
    echo "Unsupported OS: $OS" >&2
    exit 1
    ;;
esac

# ---- Install directory --------------------------------------------------------
if [ -n "${INSTALL_DIR:-}" ]; then
    : # User override
elif [ "$IS_WINDOWS" = true ]; then
    INSTALL_DIR="${LOCALAPPDATA:-$HOME/AppData/Local}/Programs/em"
else
    INSTALL_DIR="$HOME/.local/bin"
fi

# ---- Resolve latest version and Download URL ----------------------------------
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ -n "${EM_BASE_URL:-}" ]; then
    BASE="${EM_BASE_URL%/}"
    echo "Installing em from ${BASE}..."
    echo "Downloading ${ASSET}..."
    # Token goes in a header, never the URL, so it stays out of access logs.
    curl -fsSL ${EM_INSTALL_TOKEN:+--header "Authorization: Bearer $EM_INSTALL_TOKEN"} \
        "$BASE/dl/${ASSET}" -o "$TMP/$ASSET"
elif [ -n "${GITLAB_TOKEN:-}" ]; then
    if [ -z "${VERSION:-}" ]; then
        echo "Fetching latest release from GitLab..."
        VERSION=$(curl -fsSL --header "PRIVATE-TOKEN: $GITLAB_TOKEN" \
            "$GITLAB_HOST/api/v4/projects/$GITLAB_PROJECT/releases" |
            grep -o '"tag_name":"[^"]*"' | head -n1 | cut -d'"' -f4 | sed 's/^v//' || true)
        if [ -z "$VERSION" ]; then
            echo "Error: Could not retrieve latest version from GitLab." >&2
            exit 1
        fi
    fi

    echo "Installing em v${VERSION} from GitLab (eath-mind)..."
    URL="$GITLAB_HOST/api/v4/projects/$GITLAB_PROJECT/packages/generic/ai-workspace/${VERSION}/${ASSET}"

    echo "Downloading ${ASSET}..."
    curl -fsSL --header "PRIVATE-TOKEN: $GITLAB_TOKEN" "$URL" -o "$TMP/$ASSET"
else
    if [ -z "${VERSION:-}" ]; then
        echo "Fetching latest release..."
        VERSION="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" |
            grep '"tag_name"' | sed -E 's/.*"([^"]+)".*/\1/')"
    fi

    echo "Installing em ${VERSION}..."
    URL="https://github.com/${REPO}/releases/download/${VERSION}/${ASSET}"

    echo "Downloading ${ASSET}..."
    if ! curl -fsSL "$URL" -o "$TMP/$ASSET"; then
        echo "Error: could not download ${URL}" >&2
        exit 1
    fi

    # checksums.txt ships with every release; a published hash must match.
    if curl -fsSL "https://github.com/${REPO}/releases/download/${VERSION}/checksums.txt" -o "$TMP/checksums.txt" 2>/dev/null; then
        WANT="$(awk -v a="$ASSET" '$2 == a || $2 == "*" a { print $1; exit }' "$TMP/checksums.txt")"
        if [ -n "$WANT" ]; then
            GOT="$(sha256sum "$TMP/$ASSET" | awk '{print $1}')"
            if [ "$WANT" != "$GOT" ]; then
                echo "Error: checksum mismatch for ${ASSET}" >&2
                exit 1
            fi
            echo "Checksum OK"
        fi
    fi
fi

# ---- Extract -----------------------------------------------------------------
mkdir -p "$INSTALL_DIR"

case "$ASSET" in
*.tar.gz)
    tar -xzf "$TMP/$ASSET" -C "$TMP"
    ;;
*.zip)
    unzip -q "$TMP/$ASSET" -d "$TMP"
    ;;
esac

BIN_SRC="$(find "$TMP" -name "$BINARY" -type f | head -1)"
if [ -z "$BIN_SRC" ]; then
    echo "Error: could not find '$BINARY' in the downloaded archive" >&2
    exit 1
fi

if [ "$IS_WINDOWS" = true ]; then
    cp "$BIN_SRC" "$INSTALL_DIR/$BINARY"
else
    install -m 755 "$BIN_SRC" "$INSTALL_DIR/$BINARY"
fi
echo "Installed: $INSTALL_DIR/$BINARY"

# Run global installer to replace/register all global templates, skills and plugins
echo "Running post-install global registration..."
# cd to HOME first so the binary doesn't panic when the caller's cwd was deleted
(cd "$HOME" && "$INSTALL_DIR/$BINARY" install --force) || \
    echo "WARNING: post-install registration failed; run: em install --force"

# ---- PATH check --------------------------------------------------------------
if ! echo "$PATH" | tr ':' '\n' | grep -qx "$INSTALL_DIR"; then
    echo ""
    echo "NOTE: $INSTALL_DIR is not in your PATH."
    if [ "$IS_WINDOWS" = true ]; then
        echo "Run the following in PowerShell (as your user) to add it permanently:"
        echo "  [Environment]::SetEnvironmentVariable('Path', \$env:Path + ';$INSTALL_DIR', 'User')"
        echo ""
        echo "Or in cmd.exe:"
        echo "  setx PATH \"%PATH%;$INSTALL_DIR\""
        echo ""
        echo "Then restart your terminal."
    else
        echo "Add the following to your shell profile (~/.bashrc, ~/.zshrc, etc.):"
        echo "  export PATH=\"\$PATH:$INSTALL_DIR\""
    fi
fi

echo ""
echo "em ${VERSION:-from ${EM_BASE_URL:-source}} installed successfully."
echo "Run: em --version"
echo ""
echo "Optional: install system tools for better document conversion quality:"
echo "  PDF (tables/columns): poppler-utils"
if [ "$OS" = "Linux" ]; then
    echo "    sudo apt install poppler-utils pandoc   # Debian/Ubuntu"
    echo "    sudo dnf install poppler-utils pandoc   # Fedora/RHEL"
elif [ "$OS" = "Darwin" ]; then
    echo "    brew install poppler pandoc"
fi
echo "  DOCX (full formatting): pandoc"
echo "  Without these, em uses built-in extraction (plain text, lower fidelity for complex layouts)."
