#!/usr/bin/env bash
# Linux Access Manager Quickstart v2.2.4
# Installs the latest main-branch build and launches the TUI.
set -Eeuo pipefail
IFS=$'\n\t'

APP_VERSION="2.2.4"
INSTALLER_URL="https://raw.githubusercontent.com/ipunkpras/linux-access-manager/fcbb01c2aa006b3bf66d1a2bdce620d50a7e7c00/install.sh"

say() { printf '[LAM Quickstart] %s\n' "$*"; }
die() { printf '[LAM Quickstart] ERROR: %s\n' "$*" >&2; exit 1; }

[[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run with sudo/root, for example: sudo bash lam-quickstart.sh"
command -v curl >/dev/null 2>&1 || die "curl is required."
command -v bash >/dev/null 2>&1 || die "bash is required."

TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT HUP INT TERM

say "Downloading installer..."
curl --proto '=https' --tlsv1.2 -fsSL "$INSTALLER_URL" -o "$TMP/install.sh" || die "Could not download installer."
bash -n "$TMP/install.sh" || die "Downloaded installer failed Bash syntax validation."

say "Starting installation..."
LAM_REF="${LAM_REF:-main}" bash "$TMP/install.sh"

[[ -x /usr/local/bin/lam ]] || die "Installation finished but /usr/local/bin/lam is not executable."
say "Launching Linux Access Manager..."
/usr/local/bin/lam
