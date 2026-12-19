#!/usr/bin/env bash

lam_role_group() {
  case "$1" in
    super-admin) printf '%s' "$LAM_ADMIN_GROUP" ;;
    administrator) printf '%s' "$LAM_RESTRICTED_GROUP" ;;
    operator) printf '%s' "$LAM_OPERATOR_GROUP" ;;
    readonly) printf '%s' "$LAM_READONLY_GROUP" ;;
    *) return 1 ;;
  esac
}

lam_remove_managed_roles() {
  local username="$1" group
  for group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_READONLY_GROUP"; do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$group"; then
      gpasswd -d "$username" "$group" >/dev/null || return 1
    fi
  done
}

LAM_SERVICE_HELPER="/usr/local/libexec/lam-service"
LAM_SERVICE_ADMIN_HELPER="/usr/local/libexec/lam-service-admin"
LAM_SERVICE_OPERATOR_HELPER="/usr/local/libexec/lam-service-operator"
lam_service_discover() {
  [[ -x "$LAM_SERVICE_HELPER" ]] || { lam_warn "Service helper is not installed."; return 1; }
  printf '%s\n' "[SYSTEM SERVICES]"
  "$LAM_SERVICE_HELPER" discover-system
  printf '%s\n' "[USER SERVICES]"
  "$LAM_SERVICE_HELPER" discover-user
}
lam_service_select() {
  local mode="$1" input query="" row scope owner unit active sub desc display unitrow
  local -a rows=() filtered=()
  if [[ "$mode" == attach ]]; then
    while IFS= read -r row; do [[ -n "$row" ]] && rows+=("$row"); done < <({ "$LAM_SERVICE_HELPER" discover-system; "$LAM_SERVICE_HELPER" discover-user || true; })
  else
    while IFS= read -r row; do [[ -n "$row" ]] && rows+=("$row"); done < <("$LAM_SERVICE_HELPER" list)
  fi
  ((${#rows[@]} > 0)) || { lam_warn "No services available for this operation."; return 1; }
  while true; do
    filtered=()
    display=$(printf '%-5s %-8s %-16s %-38s %s\n' "NO." "SCOPE" "OWNER" "SERVICE" "STATUS")
    display+=$'\n------------------------------------------------------------------------------------------------'
    for row in "${rows[@]}"; do
      IFS=$'\t' read -r scope owner unit active sub desc <<< "$row"
      if [[ "$mode" == attach ]]; then [[ -z "$query" || "${scope,,} ${owner,,} ${unit,,} ${desc,,}" == *"${query,,}"* ]] || continue
      else [[ -z "$query" || "${row,,}" == *"${query,,}"* ]] || continue; fi
      filtered+=("$row")
      if [[ "$mode" == attach ]]; then display+=$(printf '\n%-5s %-8s %-16s %-38s %s' "${#filtered[@]}" "$scope" "$owner" "$unit" "$active/$sub")
      else display+=$(printf '\n%-5s %-8s %-16s %s' "${#filtered[@]}" "$scope" "$owner" "$unit"); fi
    done
    ui_clear; ui_header
    printf '\n  %s%s%s\n' "$UI_BOLD" "$([[ $mode == attach ]] && printf 'DISCOVERED RUNNING SERVICES' || printf 'ATTACHED SERVICES')" "$UI_RESET"
    printf '%s\n' "$display"
    printf '\n  %s%s%d matching service(s)%s\n\n' "$UI_DIM" "$UI_MUTED" "${#filtered[@]}" "$UI_RESET"
    read -r -p "Search or select (number/service; :q=cancel): " input || return 1
    case "$input" in :q|:Q|:back|:BACK|:cancel|:CANCEL) return 1 ;; esac
    if [[ -z "$input" ]]; then query=""; continue; fi
    row=""
    if [[ "$input" =~ ^[0-9]+$ ]] && ((input >= 1 && input <= ${#filtered[@]})); then row="${filtered[$((input-1))]}"
    else
      for unitrow in "${filtered[@]}"; do IFS=$'\t' read -r scope owner unit active sub desc <<< "$unitrow"; if [[ "${unit,,}" == "${input,,}" ]]; then row="$unitrow"; break; fi; done
      if [[ -z "$row" ]]; then query="$input"; continue; fi
    fi
    IFS=$'\t' read -r scope owner unit active sub desc <<< "$row"
    printf '\n%s\n' "$([[ $mode == attach ]] && printf 'SERVICE ATTACHMENT REVIEW' || printf 'SERVICE DETACHMENT REVIEW')"
    printf '%s\n' '----------------------------------------------'
    printf '  Scope   : %s\n  Owner   : %s\n  Service : %s\n' "$scope" "$owner" "$unit"
    [[ "$mode" == attach ]] && printf '  Status  : %s/%s\n' "$active" "$sub"
    lam_confirm "$([[ $mode == attach ]] && printf 'Attach this service?' || printf 'Detach this service from LAM policy?')" || return 0
    if [[ "$mode" == attach ]]; then
      "$LAM_SERVICE_HELPER" attach "$scope" "$owner" "$unit" || return 1
      if ! lam_generate_sudoers; then "$LAM_SERVICE_HELPER" detach "$scope" "$owner" "$unit" || true; return 1; fi
      lam_audit "SERVICE_ATTACH" "$scope/$owner/$unit" "SUCCESS"; lam_success "Attached $unit."
    else
      "$LAM_SERVICE_HELPER" detach "$scope" "$owner" "$unit" || return 1
      lam_generate_sudoers || return 1
      lam_audit "SERVICE_DETACH" "$scope/$owner/$unit" "SUCCESS"; lam_success "Detached $unit."
    fi
    return 0
  done
}
lam_service_attach() { lam_service_select attach; }
lam_service_detach() { lam_service_select detach; }
lam_service_list() { printf '%s\n' "Attached services (SCOPE / OWNER / UNIT):"; "$LAM_SERVICE_HELPER" list | awk -F '\t' '{printf "%-8s %-16s %s\n",$1,$2,$3}'; }

lam_generate_sudoers() {
  local tmp systemctl unit command alias_admin alias_operator
  local -a managed_units=(snmpd.service snmptrapd.service aakore.service acronis_mms.service) admin_commands=() operator_commands=()
  lam_have visudo || { lam_warn "visudo is unavailable; cannot safely install sudo policy."; return 1; }
  install -d -o root -g root -m 0755 "$(dirname "$LAM_SUDOERS")" || return 1
  tmp=$(mktemp "${LAM_SUDOERS}.tmp.XXXXXX") || return 1
  systemctl=$(command -v systemctl 2>/dev/null || true)

  {
    printf '# Managed by Linux Access Manager. Do not edit manually.\n'
    printf '%%%s ALL=(ALL:ALL) ALL\n' "$LAM_ADMIN_GROUP"
    if [[ -n "$systemctl" ]]; then
      for unit in "${managed_units[@]}"; do
        for command in start stop restart reload; do
          admin_commands+=("$systemctl $command $unit")
        done
        operator_commands+=("$systemctl status $unit" "$systemctl restart $unit")
      done
      [[ -x "$LAM_SERVICE_ADMIN_HELPER" ]] && admin_commands+=("$LAM_SERVICE_ADMIN_HELPER *")
      [[ -x "$LAM_SERVICE_OPERATOR_HELPER" ]] && operator_commands+=("$LAM_SERVICE_OPERATOR_HELPER *")
      alias_admin=$(IFS=', '; printf '%s' "${admin_commands[*]}")
      alias_operator=$(IFS=', '; printf '%s' "${operator_commands[*]}")
      printf '\nCmnd_Alias LAM_ADMIN_CMDS = %s\n' "$alias_admin"
      printf '%%%s ALL=(root) LAM_ADMIN_CMDS\n' "$LAM_RESTRICTED_GROUP"
      printf '\nCmnd_Alias LAM_OPERATOR_CMDS = %s\n' "$alias_operator"
      printf '%%%s ALL=(root) LAM_OPERATOR_CMDS\n' "$LAM_OPERATOR_GROUP"
    fi
    printf '\n# Read Only role receives no sudo grant from LAM.\n'
  } > "$tmp"

  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "visudo validation failed"
    lam_error "Generated sudoers file failed validation; existing policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" && mv -f -- "$tmp" "$LAM_SUDOERS" || {
    rm -f -- "$tmp"
    lam_error "Could not atomically install sudoers policy."
    return 1
  }
  if ! visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "final validation failed"
    return 1
  fi
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_assign_role() {
  local username="$1" role="$2" group old_group
  local -a old_roles=()
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }

  lam_ensure_role_groups
  # Capture current managed memberships so a failed update can be rolled back.
  for old_group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_READONLY_GROUP"; do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then
      old_roles+=("$old_group")
    fi
  done

  # Generate and validate the policy before changing account membership.
  lam_generate_sudoers || { lam_warn "Role assignment cancelled: sudoers policy could not be validated."; return 1; }

  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi

  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly) lam_warn "Read Only means no sudo grant from LAM. It does not make the filesystem globally read-only." ;;
    administrator|operator) lam_warn "Restricted sudo is limited to explicit commands in the generated policy. Review command paths and services for this host." ;;
  esac
}

lam_role_status() {
  local group
  printf '%s\n' "LAM managed role groups:"
  for group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_READONLY_GROUP"; do getent group "$group" || true; done
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  ui_menu "ASSIGN ROLE: $username" \
    "Super Admin - unrestricted sudo" \
    "Administrator - restricted service commands" \
    "Operator - selected service operations" \
    "Read Only - no sudo grant from LAM" || return
  choice=$UI_RESULT
  case "$choice" in
    0) role=super-admin ;;
    1) role=administrator ;;
    2) role=operator ;;
    3) role=readonly ;;
    *) return 1 ;;
  esac
  local current_roles="" managed_group
  for managed_group in "$LAM_ADMIN_GROUP" "$LAM_RESTRICTED_GROUP" "$LAM_OPERATOR_GROUP" "$LAM_READONLY_GROUP"; do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf "\n%s\n" "ROLE ASSIGNMENT REVIEW"
  printf "%s\n" "----------------------------------------------"
  printf "  Username        : %s\n" "$username"
  printf "  Current LAM role: %s\n" "${current_roles:-None}"
  printf "  New role        : %s\n" "$role"
  printf "\n%s\n" "Expected changes:"
  printf "  - Remove existing LAM-managed role memberships\n  - Add selected role membership\n  - Validate/update managed sudoers policy\n"
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
