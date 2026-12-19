#!/usr/bin/env bash
# LAM Quickstart bootstrap. Version is read from the pinned source.
set -Eeuo pipefail
IFS=$'\n\t'
SOURCE_REF="39f5c5d31ecad00a8405b32f2ffba7b38bc91c6d"
REPO="ipunkpras/linux-access-manager"
ARCHIVE_URL="https://github.com/$REPO/archive/$SOURCE_REF.tar.gz"
INSTALL_DIR="/opt/linux-access-manager"
BIN_LINK="/usr/local/bin/lam"
say() { printf '[LAM Quickstart] %s\n' "$*"; }
die() { printf '[LAM Quickstart] ERROR: %s\n' "$*" >&2; exit 1; }
[[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run with sudo/root."
for cmd in curl tar bash find install cp mv ln chmod date sed head tr; do command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"; done
[[ ! -L "$INSTALL_DIR" ]] || die "$INSTALL_DIR is a symlink; inspect it before continuing."
TMP="$(mktemp -d)"
STAGE="${INSTALL_DIR}.staging.$$"
BACKUP="${INSTALL_DIR}.backup.$(date +%Y%m%d%H%M%S)"
LINK_TMP="${BIN_LINK}.tmp.$$"
HAD_OLD=0
cleanup() { rm -rf -- "$TMP" "$STAGE"; rm -f -- "$LINK_TMP"; }
trap cleanup EXIT
say "Downloading source commit $SOURCE_REF..."
curl --proto '=https' --tlsv1.2 -fsSL "$ARCHIVE_URL" -o "$TMP/source.tar.gz" || die "Could not download source archive."
tar -xzf "$TMP/source.tar.gz" -C "$TMP" || die "Could not extract source archive."
SRC="$TMP/linux-access-manager-$SOURCE_REF"
[[ -f "$SRC/VERSION" && -f "$SRC/lam" && -d "$SRC/core" && -d "$SRC/ui" && -d "$SRC/config" && -f "$SRC/helpers/lam-user-service" && -f "$SRC/helpers/lam-user-service-admin" && -f "$SRC/helpers/lam-user-service-operator" ]] || die "Extracted source tree is incomplete."
APP_VERSION="$(tr -d '\r\n' < "$SRC/VERSION")"
SOURCE_VERSION="$(sed -n 's/^LAM_VERSION="\([^"]*\)"$/\1/p' "$SRC/lam" | head -n 1)"
[[ -n "$APP_VERSION" && "$SOURCE_VERSION" == "$APP_VERSION" ]] || die "Version mismatch: VERSION='$APP_VERSION', launcher='${SOURCE_VERSION:-unknown}'."
say "Installing Linux Access Manager $APP_VERSION..."
for required in helpers/lam-user-service helpers/lam-user-service-admin helpers/lam-user-service-operator core/common.sh core/system.sh core/audit.sh core/user.sh core/group.sh core/rbac.sh ui/theme.sh ui/menu.sh ui/screens.sh config/roles.md README.md CHANGELOG.md; do [[ -f "$SRC/$required" ]] || die "Required source file missing: $required"; done
say "Validating Bash syntax..."
while IFS= read -r -d '' file; do bash -n "$file" || die "Syntax validation failed: $file"; done < <(find "$SRC" -type f \( -name '*.sh' -o -name lam \) -print0)
say "Staging installation..."
install -d -o root -g root -m 0755 "$STAGE"
cp -a "$SRC/VERSION" "$SRC/lam" "$SRC/core" "$SRC/ui" "$SRC/config" "$SRC/helpers" "$SRC/README.md" "$SRC/CHANGELOG.md" "$STAGE/"
chmod 0755 "$STAGE/lam"
install -d -o root -g root -m 0755 /usr/local/libexec
install -o root -g root -m 0755 "$STAGE/helpers/lam-user-service" /usr/local/libexec/lam-user-service
install -o root -g root -m 0755 "$STAGE/helpers/lam-user-service-admin" /usr/local/libexec/lam-user-service-admin
install -o root -g root -m 0755 "$STAGE/helpers/lam-user-service-operator" /usr/local/libexec/lam-user-service-operator
if [[ -e "$INSTALL_DIR" ]]; then mv -- "$INSTALL_DIR" "$BACKUP"; HAD_OLD=1; fi
if ! mv -- "$STAGE" "$INSTALL_DIR"; then
  if (( HAD_OLD )); then mv -- "$BACKUP" "$INSTALL_DIR"; fi
  die "Could not activate installation; previous version restored."
fi
install -d -o root -g root -m 0755 "$(dirname "$BIN_LINK")"
ln -s "$INSTALL_DIR/lam" "$LINK_TMP"
if ! mv -Tf -- "$LINK_TMP" "$BIN_LINK"; then
  rm -rf -- "$INSTALL_DIR"
  if (( HAD_OLD )); then mv -- "$BACKUP" "$INSTALL_DIR"; fi
  die "Could not activate command symlink; previous version restored."
fi
INSTALLED_VERSION="$(tr -d '\r\n' < "$INSTALL_DIR/VERSION")"
INSTALLED_LAUNCHER_VERSION="$(sed -n 's/^LAM_VERSION="\([^"]*\)"$/\1/p' "$INSTALL_DIR/lam" | head -n 1)"
if [[ "$INSTALLED_VERSION" != "$APP_VERSION" || "$INSTALLED_LAUNCHER_VERSION" != "$APP_VERSION" ]]; then
  die "Post-install verification failed (manifest=$INSTALLED_VERSION launcher=$INSTALLED_LAUNCHER_VERSION)."
fi
say "Installed version: $INSTALLED_VERSION"
say "Installed source commit: $SOURCE_REF"
if (( HAD_OLD )); then say "Previous installation backup: $BACKUP"; fi
say "Launching LAM..."
"$BIN_LINK"
