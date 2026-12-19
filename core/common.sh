#!/usr/bin/env bash

LAM_ADMIN_GROUP="lam-dtc-super-admins"
LAM_RESTRICTED_GROUP="lam-dtc-admins"
LAM_OPERATOR_GROUP="lam-dtc-operators"
LAM_READONLY_GROUP="lam-dtc-readonly"
LAM_SUDOERS="/etc/sudoers.d/90-lam-managed"
LAM_LOG_DIR="/var/log/lam"
LAM_AUDIT_LOG="$LAM_LOG_DIR/audit.jsonl"

lam_have() { command -v "$1" >/dev/null 2>&1; }
lam_user_exists() { getent passwd "$1" >/dev/null 2>&1; }
lam_group_exists() { getent group "$1" >/dev/null 2>&1; }

lam_info()    { printf '%s◆%s %s\n' "$UI_CYAN" "$UI_RESET" "$*"; }
lam_success() { printf '%s✔%s %s\n' "$UI_GREEN" "$UI_RESET" "$*"; }
lam_warn()    { printf '%s!%s %s\n' "$UI_YELLOW" "$UI_RESET" "$*" >&2; }
lam_error()   { printf '%s✖%s %s\n' "$UI_RED" "$UI_RESET" "$*" >&2; }
lam_die() { lam_error "$*"; exit 1; }

lam_require_root() {
  [[ ${EUID:-$(id -u)} -eq 0 ]] || lam_die "Run with sudo/root: sudo ./lam"
}

lam_require_commands() {
  local cmd
  for cmd in getent id useradd usermod userdel groupadd groupdel gpasswd passwd awk grep cut date install readlink; do
    lam_have "$cmd" || lam_die "Required system command is missing: $cmd"
  done
}

lam_valid_name() { [[ "$1" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]]; }

lam_confirm() {
  local prompt="$1" answer
  ui_prompt "$prompt [y/N]" answer || return 1
  [[ "$answer" =~ ^[Yy]$ ]]
}

lam_migrate_legacy_role_groups() {
  local entry old_group new_group members username gid primary_users
  local -a mappings=(
    "lam-super-admins:$LAM_ADMIN_GROUP"
    "lam-admins:$LAM_RESTRICTED_GROUP"
    "lam-operators:$LAM_OPERATOR_GROUP"
    "lam-readonly:$LAM_READONLY_GROUP"
  )
  for entry in "${mappings[@]}"; do
    old_group="${entry%%:*}"
    new_group="${entry#*:}"
    lam_group_exists "$old_group" || continue
    lam_group_exists "$new_group" || groupadd "$new_group" || lam_die "Unable to create managed group: $new_group"
    members=$(getent group "$old_group" | awk -F: '{print $4}')
    if [[ -n "$members" ]]; then
      local IFS=','
      for username in $members; do
        [[ -n "$username" ]] || continue
        usermod -aG "$new_group" "$username" || lam_die "Could not migrate $username from $old_group to $new_group"
      done
    fi
    gid=$(getent group "$old_group" | cut -d: -f3)
    primary_users=$(getent passwd | awk -F: -v gid="$gid" '$4==gid {print $1}')
    if [[ -n "$primary_users" ]]; then
      lam_warn "Legacy group $old_group retained because it is a primary group for: $(tr '\n' ' ' <<< "$primary_users")"
      continue
    fi
    if [[ -z "$(getent group "$old_group" | awk -F: '{print $4}')" ]]; then
      groupdel "$old_group" || lam_warn "Could not remove empty legacy group $old_group."
    fi
  done
}

lam_ensure_role_groups() {
  local group
  for group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_READONLY_GROUP"; do
    if ! lam_group_exists "$group"; then
      groupadd "$group" || lam_die "Unable to create managed group: $group"
    fi
  done
  lam_migrate_legacy_role_groups
  if lam_group_exists "lam-developers" || lam_group_exists "lam-dtc-developers"; then
    lam_warn "Developer role is no longer managed by LAM. Legacy developer group(s) and memberships are retained for manual review; no users were removed."
  fi
}

lam_json_escape() {
  local value="${1-}" out='' char code hex i
  local LC_ALL=C
  for ((i=0; i<${#value}; i++)); do
    char="${value:i:1}"
    case "$char" in
      '"') out+="\\\"" ;;
      \\) out+="\\\\" ;;
      $'\b') out+="\\b" ;;
      $'\f') out+="\\f" ;;
      $'\n') out+="\\n" ;;
      $'\r') out+="\\r" ;;
      $'\t') out+="\\t" ;;
      *)
        printf -v code '%d' "'$char"
        if (( code < 32 )); then
          printf -v hex '%02X' "$code"
          out+="\\u00${hex}"
        else
          out+="$char"
        fi
        ;;
    esac
  done
  printf '%s' "$out"
}

lam_uid_min() {
  local value
  value=$(awk '$1=="UID_MIN"{print $2; exit}' /etc/login.defs 2>/dev/null || true)
  printf '%s' "${value:-1000}"
}
