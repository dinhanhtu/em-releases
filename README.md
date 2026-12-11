# em — prebuilt binaries

Download-only repository for **em**, the SDD workspace CLI. It holds release
assets and the installers, not the source code: the em source lives in a
private repository, and nothing here is buildable.

| Asset | Platform |
|---|---|
| `em-linux-x64.tar.gz` | Linux x86_64, glibc >= 2.39 (Ubuntu 24.04+, Debian 13+, Fedora 40+, RHEL 10+) |
| `em-linux-musl-x64.tar.gz` | Linux x86_64, static (musl) |
| `em-linux-arm64.tar.gz` | Linux aarch64 (Raspberry Pi, ARM servers) |
| `em-macos-arm64.tar.gz` | macOS Apple Silicon |
| `em-macos-x64.tar.gz` | macOS Intel |
| `em-windows-x64.zip` | Windows x86_64 (`em.exe` + installer scripts) |
| `checksums.txt` | SHA-256 of every asset in the release |

## Install

Linux / macOS:

```bash
curl -fsSL https://raw.githubusercontent.com/dinhanhtu/em-releases/main/install.sh | bash
```

Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/dinhanhtu/em-releases/main/install.ps1 | iex
```

Both installers read the latest release of this repository, pick the asset for
the current platform, verify its SHA-256 against the release's `checksums.txt` when present, and place the
binary on `PATH` (`~/.local/bin` on Unix, `%LOCALAPPDATA%\Programs\em` on Windows).

## Manual download

```bash
VERSION=v1.0.10
ASSET=em-linux-x64.tar.gz
curl -fLO "https://github.com/dinhanhtu/em-releases/releases/download/$VERSION/$ASSET"
curl -fLO "https://github.com/dinhanhtu/em-releases/releases/download/$VERSION/checksums.txt"
grep " $ASSET\$" checksums.txt | sha256sum -c -
tar -xzf "$ASSET"
install -m 755 em ~/.local/bin/em
```

## Availability

v1.0.10 ships Linux x64 and arm64 (glibc >= 2.39 for x64, >= 2.38 for arm64), macOS arm64 and
x64, and Windows x64. There is no Linux musl (Alpine) build: the Linux
inference backend (`ort`) publishes no musl binaries. The installers stop
with an error when the asset for your platform is missing.

## Notes

- Builds carry no credentials. Anything machine- or account-specific
  (gateway URL and key, master token) is read at runtime from the environment
  or from `~/.config/em/`.
- A release without an asset for your platform means that target has not been
  built yet; older versions may still have it.
- Issues and changes: the source repository is private. Report problems to
  <https://ninosh.us>.