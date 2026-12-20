#!/usr/bin/env bash
# LAM Quickstart bootstrap. Source is pinned to a reviewed commit.
set -Eeuo pipefail
IFS=$'\n\t'
SOURCE_REF="7d136f5a7e2a9b732e373c603e863da2c5963e46"
REPO="ipunkpras/linux-access-manager"
ARCHIVE_URL="https://github.com/$REPO/archive/$SOURCE_REF.tar.gz"
INSTALL_DIR="/opt/linux-access-manager"
BIN_LINK="/usr/local/bin/lam"
PURGE_BIN="/usr/local/sbin/lam-purge"
MANIFEST="/var/lib/lam/installed-files.sha256"
say() { printf '[LAM Quickstart] %s\n' "$*"; }
die() { printf '[LAM Quickstart] ERROR: %s\n' "$*" >&2; exit 1; }
[[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run with sudo/root."
if [[ ${1:-} == --purge ]]; then
  shift
  [[ -x "$PURGE_BIN" ]] || die "LAM purge utility is not installed."
  exec "$PURGE_BIN" "$@"
fi
if [[ ${1:-} == --dry-run-purge ]]; then
  shift
  [[ -x "$PURGE_BIN" ]] || die "LAM purge utility is not installed."
  exec "$PURGE_BIN" --dry-run "$@"
fi
for cmd in curl tar bash find install cp mv ln chmod chown date sed head tr sha256sum stat awk; do command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"; done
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
[[ -f "$SRC/VERSION" && -f "$SRC/lam" && -d "$SRC/core" && -d "$SRC/ui" && -d "$SRC/config" && -f "$SRC/config/rbac/roles.tsv" && -f "$SRC/helpers/lam-service" && -f "$SRC/helpers/lam-service-admin" && -f "$SRC/helpers/lam-service-operator" && -f "$SRC/lam-purge.sh" ]] || die "Extracted source tree is incomplete."
APP_VERSION="$(tr -d '\r\n' < "$SRC/VERSION")"
SOURCE_VERSION="$(sed -n 's/^LAM_VERSION="\([^"]*\)"$/\1/p' "$SRC/lam" | head -n 1)"
[[ -n "$APP_VERSION" && "$SOURCE_VERSION" == "$APP_VERSION" ]] || die "Version mismatch: VERSION='$APP_VERSION', launcher='${SOURCE_VERSION:-unknown}'."
for required in helpers/lam-service helpers/lam-service-admin helpers/lam-service-operator core/common.sh core/system.sh core/audit.sh core/user.sh core/group.sh core/rbac.sh ui/theme.sh ui/menu.sh ui/screens.sh config/roles.md config/rbac/roles.tsv README.md CHANGELOG.md lam-purge.sh; do [[ -f "$SRC/$required" ]] || die "Required source file missing: $required"; done
say "Validating Bash syntax..."
while IFS= read -r -d '' file; do bash -n "$file" || die "Syntax validation failed: $file"; done < <(find "$SRC" -type f \( -name '*.sh' -o -name lam -o -path "$SRC/helpers/lam-service*" \) -print0)
say "Staging installation..."
install -d -o root -g root -m 0755 "$STAGE"
cp -a "$SRC/VERSION" "$SRC/lam" "$SRC/core" "$SRC/ui" "$SRC/config" "$SRC/helpers" "$SRC/README.md" "$SRC/CHANGELOG.md" "$STAGE/"
chown -R root:root "$STAGE"
chmod 0755 "$STAGE/lam"
chmod 0644 "$STAGE/config/rbac/roles.tsv"
install -d -o root -g root -m 0755 /usr/local/libexec /usr/local/sbin /var/lib/lam
install -o root -g root -m 0755 "$STAGE/helpers/lam-service" /usr/local/libexec/lam-service
install -o root -g root -m 0755 "$STAGE/helpers/lam-service-admin" /usr/local/libexec/lam-service-admin
install -o root -g root -m 0755 "$STAGE/helpers/lam-service-operator" /usr/local/libexec/lam-service-operator
install -o root -g root -m 0755 "$SRC/lam-purge.sh" "$PURGE_BIN"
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
# Record hashes only for files installed by this version. Runtime data is handled by exact-path checks in lam-purge.sh.
: > "$MANIFEST"
while IFS= read -r -d '' file; do sha256sum -- "$file" >> "$MANIFEST"; done < <(find "$INSTALL_DIR" -type f -print0)
for file in /usr/local/libexec/lam-service /usr/local/libexec/lam-service-admin /usr/local/libexec/lam-service-operator "$PURGE_BIN"; do sha256sum -- "$file" >> "$MANIFEST"; done
chown root:root "$MANIFEST"; chmod 0600 "$MANIFEST"
INSTALLED_VERSION="$(tr -d '\r\n' < "$INSTALL_DIR/VERSION")"
[[ "$INSTALLED_VERSION" == "$APP_VERSION" ]] || die "Post-install verification failed."
say "Installed version: $INSTALLED_VERSION"
say "Installed source commit: $SOURCE_REF"
if (( HAD_OLD )); then say "Previous installation backup: $BACKUP"; fi
say "Launching LAM..."
"$BIN_LINK"
