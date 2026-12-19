#!/usr/bin/env bash
# Compatibility entry point; canonical installation logic is in lam-quickstart.sh.
set -Eeuo pipefail
IFS=$'\n\t'
REPO="ipunkpras/linux-access-manager"
BOOTSTRAP_URL="https://raw.githubusercontent.com/$REPO/main/lam-quickstart.sh"
TMP="$(mktemp)"
cleanup() { rm -f -- "$TMP"; }
trap cleanup EXIT
[[ ${EUID:-$(id -u)} -eq 0 ]] || { printf '[LAM Installer] Run with sudo/root.\n' >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { printf '[LAM Installer] curl is required.\n' >&2; exit 1; }
curl --proto '=https' --tlsv1.2 -fsSL "$BOOTSTRAP_URL" -o "$TMP"
exec bash "$TMP" "$@"
