#!/usr/bin/env bash
# em installer
# Downloads the correct pre-built Rust binary and places it on $PATH.
# Sources, first match wins:
#   EM_BASE_URL (+ EM_INSTALL_TOKEN)  an `em master` reached e.g. via Cloudflare tunnel
#   (default)                         GitHub Releases
# Usage: curl -fsSL https://raw.githubusercontent.com/dinhanhtu/em-releases/main/install.sh | bash

set -euo pipefail

REPO="dinhanhtu/em-releases"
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

# ---- Checksum helpers ----------------------------------------------------------
# Stock macOS has `shasum` but no `sha256sum`; Linux/Windows (Git Bash) the reverse.
# Exercised end to end by scripts/test-install-checksum.sh.
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        return 127
    fi
}

# verify_checksum ARCHIVE CHECKSUMS_FILE ASSET
# A published hash must match; no hash tool is an error, never a silent skip.
verify_checksum() {
    local want got
    want="$(awk -v a="$3" '$2 == a || $2 == "*" a { print $1; exit }' "$2")"
    [ -n "$want" ] || return 0
    if ! got="$(sha256_of "$1")" || [ -z "$got" ]; then
        echo "Error: cannot verify ${3}: neither sha256sum nor shasum is available" >&2
        return 1
    fi
    if [ "$want" != "$got" ]; then
        echo "Error: checksum mismatch for ${3}" >&2
        return 1
    fi
    echo "Checksum OK"
}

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
        verify_checksum "$TMP/$ASSET" "$TMP/checksums.txt" "$ASSET" || exit 1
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
    # Temp file in the same directory + rename: the swap is atomic, and a running em keeps its
    # old inode. Writing straight onto the target would leave a window with no binary at all.
    STAGED="$INSTALL_DIR/.$BINARY.new.$$"
    trap 'rm -rf "$TMP" "$STAGED"' EXIT
    install -m 755 "$BIN_SRC" "$STAGED"
    mv -f "$STAGED" "$INSTALL_DIR/$BINARY"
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
