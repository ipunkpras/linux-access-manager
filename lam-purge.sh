#!/usr/bin/env bash
# Linux Access Manager safe artifact purge.
set -Eeuo pipefail
IFS=$'\n\t'
APP_DIR=/opt/linux-access-manager
BIN_LINK=/usr/local/bin/lam
PURGE_BIN=/usr/local/sbin/lam-purge
HELPER_DIR=/usr/local/libexec
MANIFEST=/var/lib/lam/installed-files.sha256
SUDOERS=/etc/sudoers.d/90-lam-managed
REGISTRY=/etc/lam/services.tsv
LEGACY_REGISTRY=/etc/lam/user-services.tsv
RBAC_MANIFEST=/etc/lam/rbac/managed-groups.tsv
POLICY_DIR=/etc/lam/user-service-policies
AUDIT_DIR=/var/log/lam
DRY_RUN=0
BACKUP=""
die(){ printf '[LAM Purge] ERROR: %s\n' "$*" >&2; exit 1; }
say(){ printf '[LAM Purge] %s\n' "$*"; }
[[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run as root."
while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --backup) shift; (($#)) || die "--backup requires a destination path"; BACKUP=$1 ;;
    -h|--help) printf 'Usage: lam-purge [--dry-run] [--backup /path/to/archive]\n'; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

# Only remove installed files whose current content still matches the install manifest.
declare -a safe_files=() skipped_files=()
if [[ -f "$MANIFEST" && ! -L "$MANIFEST" ]]; then
  while IFS=' ' read -r expected path; do
    [[ -n "$expected" && "$path" == /* ]] || continue
    [[ -f "$path" && ! -L "$path" ]] || continue
    actual=$(sha256sum -- "$path" | awk '{print $1}')
    if [[ "$actual" == "$expected" ]]; then safe_files+=("$path"); else skipped_files+=("$path"); fi
  done < "$MANIFEST"
else
  say "Install manifest is missing; only independently verified LAM artifacts will be considered."
fi

# Runtime-created files are removed only when they are root-owned regular files at exact LAM paths.
runtime_files=()
for path in "$REGISTRY" "$LEGACY_REGISTRY" "$RBAC_MANIFEST" "$SUDOERS" "$AUDIT_DIR/audit.jsonl"; do
  if [[ -f "$path" && ! -L "$path" && $(stat -c '%u' "$path" 2>/dev/null || echo x) == 0 ]]; then
    case "$path" in
      "$SUDOERS")
        grep -q '^# Managed by Linux Access Manager\.' "$path" && runtime_files+=("$path") || skipped_files+=("$path")
        ;;
      *) runtime_files+=("$path") ;;
    esac
  fi
done
if [[ -d "$POLICY_DIR" && ! -L "$POLICY_DIR" ]]; then
  while IFS= read -r -d "" policy; do
    if [[ ! -L "$policy" && $(stat -c "%u" "$policy" 2>/dev/null || echo x) == 0 ]]; then runtime_files+=("$policy"); else skipped_files+=("$policy"); fi
  done < <(find "$POLICY_DIR" -maxdepth 1 -type f -name "*.policy" -print0)
fi

say "The following LAM-owned files are eligible for removal:"
printf '  %s\n' "${safe_files[@]:-}"
printf '  %s\n' "${runtime_files[@]:-}"
if (("${#skipped_files[@]}")); then
  say "Modified or unverified files will be preserved:"
  printf '  %s\n' "${skipped_files[@]}"
fi
say "LAM-managed Linux users and groups will NOT be deleted."
say "Systemd units, application configuration, SSH keys, and running services will NOT be changed."

if [[ -n "$BACKUP" ]]; then
  [[ "$BACKUP" == /* ]] || die "Backup path must be absolute."
  [[ ! -e "$BACKUP" ]] || die "Backup destination already exists."
  backup_items=()
  for path in "${safe_files[@]}" "${runtime_files[@]}"; do [[ -e "$path" ]] && backup_items+=("$path"); done
  for path in "$APP_DIR" "$MANIFEST"; do [[ -e "$path" ]] && backup_items+=("$path"); done
  (("${#backup_items[@]}")) && tar -czf "$BACKUP" -- "${backup_items[@]}" || die "Backup creation failed."
  chmod 0600 "$BACKUP"
  say "Backup created: $BACKUP"
fi

if (( DRY_RUN )); then say "Dry run complete; no files were removed."; exit 0; fi
if [[ -t 0 ]]; then
  read -r -p "Type PURGE to remove LAM artifacts: " answer
  [[ "$answer" == PURGE ]] || { say "Cancelled."; exit 0; }
else
  die "Non-interactive purge requires --dry-run or an interactive terminal."
fi

if [[ -L "$BIN_LINK" && "$(readlink -- "$BIN_LINK")" == "$APP_DIR/lam" ]]; then rm -f -- "$BIN_LINK"; fi

# Remove only checksum-matching manifest files and explicitly verified runtime files.
for path in "${safe_files[@]}" "${runtime_files[@]}"; do rm -f -- "$path"; done
# Remove helper files only when their checksums were recorded and matched above.
# Remove the installed application tree only if every regular file is in the manifest and unchanged.
if [[ -d "$APP_DIR" && ! -L "$APP_DIR" ]]; then
  app_safe=1
  while IFS= read -r -d '' file; do
    expected=$(awk -v p="$file" '$2==p {print $1; exit}' "$MANIFEST" 2>/dev/null || true)
    actual=$(sha256sum -- "$file" | awk '{print $1}')
    [[ -n "$expected" && "$expected" == "$actual" ]] || app_safe=0
  done < <(find "$APP_DIR" -type f -print0)
  if (( app_safe )); then rm -rf -- "$APP_DIR"; else say "Preserved $APP_DIR because it contains modified or untracked files."; fi
fi
# Remove only empty LAM-owned directories; never recursively remove shared parent directories.
for old_dir in /opt/linux-access-manager.backup.* /opt/linux-access-manager.staging.*; do
  [[ -d "$old_dir" && ! -L "$old_dir" ]] || continue
  if [[ "$(stat -c "%u" "$old_dir" 2>/dev/null || echo x)" == 0 && -f "$old_dir/VERSION" && -f "$old_dir/lam" && -d "$old_dir/core" ]]; then rm -rf -- "$old_dir"; else say "Preserved unverified directory: $old_dir"; fi
done
for dir in "$HELPER_DIR" "$AUDIT_DIR" "$POLICY_DIR" /etc/lam/rbac /etc/lam /var/lib/lam; do
  [[ -d "$dir" && ! -L "$dir" ]] && rmdir -- "$dir" 2>/dev/null || true
done
if [[ -f "$MANIFEST" && ! -L "$MANIFEST" && $(stat -c "%u" "$MANIFEST" 2>/dev/null || echo x) == 0 ]]; then rm -f -- "$MANIFEST"; fi
say "Purge completed. Review any preserved files listed above."
