#!/usr/bin/env bash

lam_audit() {
  local action="${1:-UNKNOWN}" target="${2:--}" result="${3:-SUCCESS}" detail="${4:-}"
  local actor timestamp
  actor="${SUDO_USER:-root}"
  timestamp=$(date -Is 2>/dev/null || date '+%Y-%m-%dT%H:%M:%S%z')
  install -d -o root -g root -m 0700 "$LAM_LOG_DIR" || return 1
  (umask 077; printf '{"timestamp":"%s","actor":"%s","action":"%s","target":"%s","result":"%s","detail":"%s"}\n' \
    "$(lam_json_escape "$timestamp")" \
    "$(lam_json_escape "$actor")" \
    "$(lam_json_escape "$action")" \
    "$(lam_json_escape "$target")" \
    "$(lam_json_escape "$result")" \
    "$(lam_json_escape "$detail")" >> "$LAM_AUDIT_LOG") || return 1
  chown root:root "$LAM_AUDIT_LOG" 2>/dev/null || return 1
  chmod 0600 "$LAM_AUDIT_LOG"
}

lam_audit_view() {
  if [[ -r "$LAM_AUDIT_LOG" ]]; then
    tail -n 40 "$LAM_AUDIT_LOG"
  else
    lam_info "No audit events recorded yet."
  fi
}
