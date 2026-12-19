#!/usr/bin/env bash
# Linux Access Manager installer/updater v2.2.9
set -Eeuo pipefail
IFS=$'\n\t'

APP_VERSION="2.2.9"
APP="linux-access-manager"
INSTALL_DIR="/opt/$APP"
BIN_LINK="/usr/local/bin/lam"
REF="${LAM_REF:-main}"
ARCHIVE_URL="https://github.com/ipunkpras/linux-access-manager/archive/refs/heads/${REF}.tar.gz"

say() { printf '[INFO] %s\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

[[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run with sudo/root."
command -v curl >/dev/null 2>&1 || die "curl is required."
command -v tar >/dev/null 2>&1 || die "tar is required."
command -v bash >/dev/null 2>&1 || die "bash is required."

[[ ! -L "$INSTALL_DIR" ]] || die "Install path is a symlink; inspect it and remove it before upgrading."

TMP="$(mktemp -d)"
STAGE="${INSTALL_DIR}.staging.$$"
BACKUP="${INSTALL_DIR}.backup.$(date +%Y%m%d%H%M%S)"
LINK_TMP="${BIN_LINK}.tmp.$$"
HAD_OLD=0
cleanup() { rm -rf -- "$TMP" "$STAGE"; rm -f -- "$LINK_TMP"; }
trap cleanup EXIT

curl --proto '=https' --tlsv1.2 -fsSL "$ARCHIVE_URL" -o "$TMP/source.tar.gz" || die "Could not download source archive."
tar -xzf "$TMP/source.tar.gz" -C "$TMP" || die "Could not extract source archive."
SRC="$TMP/linux-access-manager-${REF}"
[[ -f "$SRC/lam" && -d "$SRC/core" && -d "$SRC/ui" && -d "$SRC/config" ]] || die "Source tree is incomplete."
SOURCE_VERSION="$(sed -n 's/^LAM_VERSION="\\([^"]*\\)"$/\\1/p' "$SRC/lam" | head -n 1)"
[[ "$SOURCE_VERSION" == "$APP_VERSION" ]] || die "Source version mismatch: expected $APP_VERSION, got ${SOURCE_VERSION:-unknown}."
for required in core/common.sh core/system.sh core/audit.sh core/user.sh core/group.sh core/rbac.sh ui/theme.sh ui/menu.sh ui/screens.sh config/roles.md; do
  [[ -f "$SRC/$required" ]] || die "Required source file missing: $required"
done
while IFS= read -r -d '' file; do bash -n "$file" || die "Syntax check failed: $file"; done < <(find "$SRC" -type f \( -name '*.sh' -o -name lam \) -print0)

install -d -o root -g root -m 0755 "$STAGE"
cp -a "$SRC/lam" "$SRC/core" "$SRC/ui" "$SRC/config" "$SRC/README.md" "$SRC/CHANGELOG.md" "$STAGE/"
chmod 0755 "$STAGE/lam"

if [[ -e "$INSTALL_DIR" && ! -L "$INSTALL_DIR" ]]; then
  mv -- "$INSTALL_DIR" "$BACKUP"
  HAD_OLD=1
fi
if ! mv -- "$STAGE" "$INSTALL_DIR"; then
  if (( HAD_OLD )); then mv -- "$BACKUP" "$INSTALL_DIR"; fi
  die "Activation failed; previous installation restored."
fi

install -d -o root -g root -m 0755 "$(dirname "$BIN_LINK")"
ln -s "$INSTALL_DIR/lam" "$LINK_TMP"
if ! mv -Tf -- "$LINK_TMP" "$BIN_LINK"; then
  rm -rf -- "$INSTALL_DIR"
  if (( HAD_OLD )); then mv -- "$BACKUP" "$INSTALL_DIR"; fi
  die "Could not activate command symlink; previous installation restored."
fi

say "Linux Access Manager $APP_VERSION installed successfully."
(( HAD_OLD == 0 )) || say "Previous installation backup: $BACKUP"
say "Run: sudo lam"
