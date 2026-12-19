#!/usr/bin/env bash
# Linux Access Manager installer/updater v2.2.1
set -Eeuo pipefail
IFS=$'\n\t'
APP_VERSION="2.2.1"
APP="linux-access-manager"
INSTALL_DIR="/opt/$APP"
BIN_LINK="/usr/local/bin/lam"
ARCHIVE_URL="https://github.com/ipunkpras/linux-access-manager/archive/refs/heads/main.zip"
say(){ printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
die(){ printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
[[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run with sudo."
command -v curl >/dev/null 2>&1 || die "curl is required."
command -v unzip >/dev/null 2>&1 || die "unzip is required. No packages are installed automatically."
TMP="$(mktemp -d)"
STAGE="${INSTALL_DIR}.staging.$$"
BACKUP="${INSTALL_DIR}.backup.$(date +%Y%m%d%H%M%S)"
cleanup(){ rm -rf -- "$TMP" "$STAGE"; }
trap cleanup EXIT
curl -fsSL "$ARCHIVE_URL" -o "$TMP/source.zip"
unzip -q "$TMP/source.zip" -d "$TMP/source"
SRC="$TMP/source/linux-access-manager-main"
[[ -f "$SRC/lam" && -d "$SRC/core" && -d "$SRC/ui" ]] || die "Source tree is incomplete."
while IFS= read -r -d '' file; do bash -n "$file" || die "Syntax check failed: $file"; done < <(find "$SRC" -type f \( -name '*.sh' -o -name lam \) -print0)
mkdir -p "$STAGE"
cp -a "$SRC/lam" "$SRC/core" "$SRC/ui" "$SRC/config" "$SRC/README.md" "$SRC/CHANGELOG.md" "$SRC/LICENSE" "$STAGE/"
chmod 0755 "$STAGE/lam"
if [[ -e "$INSTALL_DIR" ]]; then mv "$INSTALL_DIR" "$BACKUP"; fi
if ! mv "$STAGE" "$INSTALL_DIR"; then
  [[ ! -e "$BACKUP" ]] || mv "$BACKUP" "$INSTALL_DIR"
  die "Activation failed; previous install restored."
fi
mkdir -p "$(dirname "$BIN_LINK")"
ln -sfn "$INSTALL_DIR/lam" "$BIN_LINK"
say "Linux Access Manager $APP_VERSION installed successfully."
[[ ! -e "$BACKUP" ]] || say "Previous installation backup: $BACKUP"
say "Run: sudo lam"
