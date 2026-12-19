#!/usr/bin/env bash

lam_role_group() {
  case "$1" in
    super-admin) printf '%s' "$LAM_ADMIN_GROUP" ;;
    administrator) printf '%s' "$LAM_RESTRICTED_GROUP" ;;
    operator) printf '%s' "$LAM_OPERATOR_GROUP" ;;
    developer) printf '%s' "$LAM_DEVELOPER_GROUP" ;;
    readonly) printf '%s' "$LAM_READONLY_GROUP" ;;
    *) return 1 ;;
  esac
}

lam_remove_managed_roles() {
  local username="$1" group
  for group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_DEVELOPER_GROUP" "$LAM_READONLY_GROUP"; do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$group"; then
      gpasswd -d "$username" "$group" >/dev/null || return 1
    fi
  done
}

lam_generate_sudoers() {
  local tmp systemctl journalctl
  lam_have visudo || { lam_warn "visudo is unavailable; cannot safely install sudo policy."; return 1; }
  tmp=$(mktemp) || return 1
  systemctl=$(command -v systemctl 2>/dev/null || true)
  journalctl=$(command -v journalctl 2>/dev/null || true)

  {
    printf '# Managed by Linux Access Manager. Do not edit manually.\n'
    printf '%%%s ALL=(ALL:ALL) ALL\n' "$LAM_ADMIN_GROUP"

    if [[ -n "$systemctl" ]]; then
      printf '\nCmnd_Alias LAM_ADMIN_CMDS = %s status nginx, %s restart nginx, %s reload nginx\n' "$systemctl" "$systemctl" "$systemctl"
      printf '%%%s ALL=(root) LAM_ADMIN_CMDS\n' "$LAM_RESTRICTED_GROUP"

      printf '\nCmnd_Alias LAM_OPERATOR_CMDS = %s status nginx, %s restart nginx\n' "$systemctl" "$systemctl"
      printf '%%%s ALL=(root) LAM_OPERATOR_CMDS\n' "$LAM_OPERATOR_GROUP"
    fi

    if [[ -n "$journalctl" ]]; then
      printf '\n# Journal access is intentionally not granted through sudo by default.\n'
    fi
  } > "$tmp"
  chmod 0440 "$tmp"

  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "visudo validation failed"
    lam_error "Generated sudoers file failed validation; existing policy was not changed."
    return 1
  fi

  install -o root -g root -m 0440 "$tmp" "$LAM_SUDOERS"
  rm -f "$tmp"
  if ! visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "final validation failed"
    return 1
  fi
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_assign_role() {
  local username="$1" role="$2" group
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }

  lam_ensure_role_groups
  lam_remove_managed_roles "$username" || { lam_error "Could not remove previous LAM role memberships."; return 1; }
  usermod -aG "$group" "$username" || return 1

  if ! lam_generate_sudoers; then
    lam_warn "Role group membership was changed, but sudoers policy could not be refreshed."
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."

  case "$role" in
    developer)
      lam_warn "Developer group membership alone does not grant application-directory access. Configure per-application ownership/ACL separately."
      ;;
    readonly)
      lam_warn "Read Only means no sudo grant from LAM. It does not make the filesystem globally read-only."
      ;;
    administrator|operator)
      lam_warn "Restricted sudo is limited to the explicit commands in the generated sudoers policy. Review command paths and service names for this host."
      ;;
  esac
}

lam_role_status() {
  local group
  printf '%s\n' "LAM managed role groups:"
  for group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_DEVELOPER_GROUP" "$LAM_READONLY_GROUP"; do
    getent group "$group" || true
  done
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role
  lam_select_user "Username to assign a role" || return
  username="$SELECTED_USER"
  ui_menu "ASSIGN ROLE: $username" \
    "Super Admin - unrestricted sudo" \
    "Administrator - restricted service commands" \
    "Operator - selected service operations" \
    "Developer - no sudo; application access configured separately" \
    "Read Only - no sudo grant from LAM" || return
  choice=$UI_RESULT
  case "$choice" in
    0) role=super-admin ;;
    1) role=administrator ;;
    2) role=operator ;;
    3) role=developer ;;
    4) role=readonly ;;
  esac
  printf '\nSelected role: %s\n' "$role"
  lam_warn "LAM only removes memberships in its own role groups. It does not revoke custom sudoers rules, wheel/sudo membership, capabilities, container-daemon access, or external privilege paths."
  lam_confirm "Apply '$role' to '$username'?" || { lam_info "Cancelled."; return; }
  lam_assign_role "$username" "$role"
}
