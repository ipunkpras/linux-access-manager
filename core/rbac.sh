#!/usr/bin/env bash

LAM_SERVICE_HELPER="/usr/local/libexec/lam-service"
LAM_SERVICE_ADMIN_HELPER="/usr/local/libexec/lam-service-admin"
LAM_SERVICE_OPERATOR_HELPER="/usr/local/libexec/lam-service-operator"
LAM_RBAC_ROLES_FILE="${LAM_ROOT:-/opt/linux-access-manager}/config/rbac/roles.tsv"
LAM_RBAC_MANIFEST="/etc/lam/rbac/managed-groups.tsv"

lam_rbac_roles() {
  [[ -f "$LAM_RBAC_ROLES_FILE" && ! -L "$LAM_RBAC_ROLES_FILE" && -r "$LAM_RBAC_ROLES_FILE" ]] || { lam_error "Role registry is missing or is not a regular file: $LAM_RBAC_ROLES_FILE"; return 1; }
  [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" == "root:root:644" ]] || { lam_error "Role registry must be root-owned mode 0644."; return 1; }
  awk -F '\t' '
    NF >= 4 && $1 !~ /^#/ && $1 != "" {
      count++
      if ($1 !~ /^[a-z][a-z0-9-]*$/ || $2 !~ /^[a-z_][a-z0-9_-]*[$]?$/ || $3 == "" ||
          $4 !~ /^(ALL|none|status|start|stop|restart|reload)(,(status|start|stop|restart|reload))*$/ ||
          seen_role[$1]++ || seen_group[$2]++) bad=1
      if (($1 == "super-admin") != ($4 == "ALL")) bad=1
      print $1 "\t" $2 "\t" $3 "\t" $4
    }
    END { if (bad || count == 0) exit 1 }
  ' "$LAM_RBAC_ROLES_FILE"
}

lam_role_group() {
  local role="$1" r g d a
  while IFS=$'\t' read -r r g d a; do
    [[ "$r" == "$role" ]] && { printf '%s' "$g"; return 0; }
  done < <(lam_rbac_roles)
  return 1
}

lam_role_actions() {
  local wanted="$1" r g d a
  while IFS=$'\t' read -r r g d a; do
    [[ "$r" == "$wanted" ]] && { printf '%s' "$a"; return 0; }
  done < <(lam_rbac_roles)
  return 1
}

lam_role_description() {
  local wanted="$1" r g d a
  while IFS=$'\t' read -r r g d a; do
    [[ "$r" == "$wanted" ]] && { printf '%s' "$d"; return 0; }
  done < <(lam_rbac_roles)
  return 1
}

lam_managed_groups() {
  local r g d a
  while IFS=$'\t' read -r r g d a; do printf '%s\n' "$g"; done < <(lam_rbac_roles)
}

lam_role_group_is_managed() {
  local wanted="$1" group
  while IFS= read -r group; do [[ "$group" == "$wanted" ]] && return 0; done < <(lam_managed_groups)
  return 1
}

lam_remove_managed_roles() {
  local username="$1" group
  while IFS= read -r group; do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$group"; then
      gpasswd -d "$username" "$group" >/dev/null || return 1
    fi
  done < <(lam_managed_groups)
}

lam_rbac_manifest_record() {
  local group="$1"
  [[ -r "$LAM_RBAC_MANIFEST" ]] || return 1
  awk -F '\t' -v g="$group" '$1==g {print $2 "\t" $3; found=1} END{if(!found) exit 1}' "$LAM_RBAC_MANIFEST"
}

lam_rbac_manifest_structure_valid() {
  local group gid role expected
  awk -F '\t' '
    NF != 3 || $1 !~ /^[a-z_][a-z0-9_-]*[$]?$/ || $2 !~ /^[0-9]+$/ || $3 !~ /^[a-z][a-z0-9-]*$/ {bad=1}
    seen_group[$1]++ || seen_role[$3]++ {bad=1}
    END {if (NR == 0 || bad) exit 1}
  ' "$LAM_RBAC_MANIFEST" || { lam_error "RBAC ownership manifest is malformed or contains duplicate records."; return 1; }
  while IFS=

lam_rbac_build_sudoers_candidate() {
  local tmp role group description actions scope owner unit action helper alias super_group
  local registry_rows user_record user_uid joined
  local -a commands=() action_list=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; refusing to generate sudoers."; return 1; }
  lam_have visudo || { lam_warn "visudo is unavailable; cannot safely install sudo policy."; return 1; }
  [[ -x "$LAM_SERVICE_HELPER" && -x "$LAM_SERVICE_ADMIN_HELPER" && -x "$LAM_SERVICE_OPERATOR_HELPER" ]] || {
    lam_warn "LAM service helpers are not installed."; return 1;
  }
  registry_rows=$("$LAM_SERVICE_HELPER" list) || { lam_error "Could not securely read the attached service registry."; return 1; }
  install -d -o root -g root -m 0755 "$(dirname "$LAM_SUDOERS")" || return 1
  tmp=$(mktemp "${LAM_SUDOERS}.tmp.XXXXXX") || return 1
  super_group=$(lam_role_group super-admin) || { rm -f -- "$tmp"; return 1; }
  {
    printf '# Managed by Linux Access Manager. Do not edit manually.\n'
    printf '%%%s ALL=(ALL:ALL) ALL\n' "$super_group"
    while IFS=$'\t' read -r role group description actions; do
      [[ "$role" == super-admin || "$actions" == none || "$actions" == ALL ]] && continue
      commands=()
      while IFS=$'\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { lam_error "Invalid system-service owner in registry."; rm -f -- "$tmp"; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { lam_error "Invalid user-service owner in registry."; rm -f -- "$tmp"; return 1; }
          user_record=$(getent passwd "$owner") || { lam_error "Unknown service owner '$owner' in registry."; rm -f -- "$tmp"; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { lam_error "Invalid service owner UID in registry."; rm -f -- "$tmp"; return 1; }
        else
          lam_error "Invalid service scope in registry."; rm -f -- "$tmp"; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { lam_error "Invalid service unit in registry."; rm -f -- "$tmp"; return 1; }
        IFS=',' read -r -a action_list <<< "$actions"
        for action in "${action_list[@]}"; do
          case "$action" in
            status|restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
            start|stop|reload) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
            *) lam_error "Unsupported action in role '$role'."; rm -f -- "$tmp"; return 1 ;;
          esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done <<< "$registry_rows"
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { rm -f -- "$tmp"; lam_error "Invalid system-service owner in registry."; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { rm -f -- "$tmp"; lam_error "Invalid user-service owner in registry."; return 1; }
          user_record=$(getent passwd "$owner") || { rm -f -- "$tmp"; lam_error "Unknown service owner '$owner' in registry."; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { rm -f -- "$tmp"; lam_error "Invalid service owner UID in registry."; return 1; }
        else
          rm -f -- "$tmp"; lam_error "Invalid service scope in registry."; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { rm -f -- "$tmp"; lam_error "Invalid service unit in registry."; return 1; }
        case "$actions" in
          status,restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
          *) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
        esac
        IFS=',' read -r -a _lam_action_list <<< "$actions"
        for action in "${_lam_action_list[@]}"; do
          case "$action" in status|start|stop|restart|reload) ;; *) rm -f -- "$tmp"; return 1 ;; esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done < <("$LAM_SERVICE_HELPER" list 2>/dev/null || true)
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        local joined
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r group gid role; do
    expected=$(lam_role_group "$role") || { lam_error "Manifest contains an unknown role '$role'."; return 1; }
    [[ "$expected" == "$group" ]] || { lam_error "Manifest group/role mapping mismatch for '$group'."; return 1; }
  done < "$LAM_RBAC_MANIFEST"
}

lam_rbac_validate_manifest() {
  local role group description actions record gid recorded_gid recorded_role
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "RBAC is not initialized or its ownership manifest permissions are unsafe."; return 1; }
  lam_rbac_manifest_structure_valid || return 1
  while IFS=

lam_rbac_build_sudoers_candidate() {
  local tmp role group description actions scope owner unit action helper alias super_group
  local registry_rows user_record user_uid joined
  local -a commands=() action_list=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; refusing to generate sudoers."; return 1; }
  lam_have visudo || { lam_warn "visudo is unavailable; cannot safely install sudo policy."; return 1; }
  [[ -x "$LAM_SERVICE_HELPER" && -x "$LAM_SERVICE_ADMIN_HELPER" && -x "$LAM_SERVICE_OPERATOR_HELPER" ]] || {
    lam_warn "LAM service helpers are not installed."; return 1;
  }
  registry_rows=$("$LAM_SERVICE_HELPER" list) || { lam_error "Could not securely read the attached service registry."; return 1; }
  install -d -o root -g root -m 0755 "$(dirname "$LAM_SUDOERS")" || return 1
  tmp=$(mktemp "${LAM_SUDOERS}.tmp.XXXXXX") || return 1
  super_group=$(lam_role_group super-admin) || { rm -f -- "$tmp"; return 1; }
  {
    printf '# Managed by Linux Access Manager. Do not edit manually.\n'
    printf '%%%s ALL=(ALL:ALL) ALL\n' "$super_group"
    while IFS=$'\t' read -r role group description actions; do
      [[ "$role" == super-admin || "$actions" == none || "$actions" == ALL ]] && continue
      commands=()
      while IFS=$'\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { lam_error "Invalid system-service owner in registry."; rm -f -- "$tmp"; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { lam_error "Invalid user-service owner in registry."; rm -f -- "$tmp"; return 1; }
          user_record=$(getent passwd "$owner") || { lam_error "Unknown service owner '$owner' in registry."; rm -f -- "$tmp"; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { lam_error "Invalid service owner UID in registry."; rm -f -- "$tmp"; return 1; }
        else
          lam_error "Invalid service scope in registry."; rm -f -- "$tmp"; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { lam_error "Invalid service unit in registry."; rm -f -- "$tmp"; return 1; }
        IFS=',' read -r -a action_list <<< "$actions"
        for action in "${action_list[@]}"; do
          case "$action" in
            status|restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
            start|stop|reload) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
            *) lam_error "Unsupported action in role '$role'."; rm -f -- "$tmp"; return 1 ;;
          esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done <<< "$registry_rows"
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { rm -f -- "$tmp"; lam_error "Invalid system-service owner in registry."; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { rm -f -- "$tmp"; lam_error "Invalid user-service owner in registry."; return 1; }
          user_record=$(getent passwd "$owner") || { rm -f -- "$tmp"; lam_error "Unknown service owner '$owner' in registry."; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { rm -f -- "$tmp"; lam_error "Invalid service owner UID in registry."; return 1; }
        else
          rm -f -- "$tmp"; lam_error "Invalid service scope in registry."; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { rm -f -- "$tmp"; lam_error "Invalid service unit in registry."; return 1; }
        case "$actions" in
          status,restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
          *) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
        esac
        IFS=',' read -r -a _lam_action_list <<< "$actions"
        for action in "${_lam_action_list[@]}"; do
          case "$action" in status|start|stop|restart|reload) ;; *) rm -f -- "$tmp"; return 1 ;; esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done < <("$LAM_SERVICE_HELPER" list 2>/dev/null || true)
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        local joined
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked role group exists in registry: $group"; return 1; }
    IFS=

lam_rbac_build_sudoers_candidate() {
  local tmp role group description actions scope owner unit action helper alias super_group
  local registry_rows user_record user_uid joined
  local -a commands=() action_list=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; refusing to generate sudoers."; return 1; }
  lam_have visudo || { lam_warn "visudo is unavailable; cannot safely install sudo policy."; return 1; }
  [[ -x "$LAM_SERVICE_HELPER" && -x "$LAM_SERVICE_ADMIN_HELPER" && -x "$LAM_SERVICE_OPERATOR_HELPER" ]] || {
    lam_warn "LAM service helpers are not installed."; return 1;
  }
  registry_rows=$("$LAM_SERVICE_HELPER" list) || { lam_error "Could not securely read the attached service registry."; return 1; }
  install -d -o root -g root -m 0755 "$(dirname "$LAM_SUDOERS")" || return 1
  tmp=$(mktemp "${LAM_SUDOERS}.tmp.XXXXXX") || return 1
  super_group=$(lam_role_group super-admin) || { rm -f -- "$tmp"; return 1; }
  {
    printf '# Managed by Linux Access Manager. Do not edit manually.\n'
    printf '%%%s ALL=(ALL:ALL) ALL\n' "$super_group"
    while IFS=$'\t' read -r role group description actions; do
      [[ "$role" == super-admin || "$actions" == none || "$actions" == ALL ]] && continue
      commands=()
      while IFS=$'\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { lam_error "Invalid system-service owner in registry."; rm -f -- "$tmp"; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { lam_error "Invalid user-service owner in registry."; rm -f -- "$tmp"; return 1; }
          user_record=$(getent passwd "$owner") || { lam_error "Unknown service owner '$owner' in registry."; rm -f -- "$tmp"; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { lam_error "Invalid service owner UID in registry."; rm -f -- "$tmp"; return 1; }
        else
          lam_error "Invalid service scope in registry."; rm -f -- "$tmp"; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { lam_error "Invalid service unit in registry."; rm -f -- "$tmp"; return 1; }
        IFS=',' read -r -a action_list <<< "$actions"
        for action in "${action_list[@]}"; do
          case "$action" in
            status|restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
            start|stop|reload) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
            *) lam_error "Unsupported action in role '$role'."; rm -f -- "$tmp"; return 1 ;;
          esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done <<< "$registry_rows"
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { rm -f -- "$tmp"; lam_error "Invalid system-service owner in registry."; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { rm -f -- "$tmp"; lam_error "Invalid user-service owner in registry."; return 1; }
          user_record=$(getent passwd "$owner") || { rm -f -- "$tmp"; lam_error "Unknown service owner '$owner' in registry."; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { rm -f -- "$tmp"; lam_error "Invalid service owner UID in registry."; return 1; }
        else
          rm -f -- "$tmp"; lam_error "Invalid service scope in registry."; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { rm -f -- "$tmp"; lam_error "Invalid service unit in registry."; return 1; }
        case "$actions" in
          status,restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
          *) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
        esac
        IFS=',' read -r -a _lam_action_list <<< "$actions"
        for action in "${_lam_action_list[@]}"; do
          case "$action" in status|start|stop|restart|reload) ;; *) rm -f -- "$tmp"; return 1 ;; esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done < <("$LAM_SERVICE_HELPER" list 2>/dev/null || true)
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        local joined
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r recorded_gid recorded_role <<< "$record"
    gid=$(getent group "$group" | cut -d: -f3)
    [[ -n "$gid" && "$gid" == "$recorded_gid" && "$recorded_role" == "$role" ]] || {
      lam_error "RBAC drift: group '$group' is missing or its GID/role differs from the ownership manifest."
      return 1
    }
  done < <(lam_rbac_roles)
  return 0
}

lam_rbac_build_sudoers_candidate() {
  local tmp role group description actions scope owner unit action helper alias super_group
  local registry_rows user_record user_uid joined
  local -a commands=() action_list=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; refusing to generate sudoers."; return 1; }
  lam_have visudo || { lam_warn "visudo is unavailable; cannot safely install sudo policy."; return 1; }
  [[ -x "$LAM_SERVICE_HELPER" && -x "$LAM_SERVICE_ADMIN_HELPER" && -x "$LAM_SERVICE_OPERATOR_HELPER" ]] || {
    lam_warn "LAM service helpers are not installed."; return 1;
  }
  registry_rows=$("$LAM_SERVICE_HELPER" list) || { lam_error "Could not securely read the attached service registry."; return 1; }
  install -d -o root -g root -m 0755 "$(dirname "$LAM_SUDOERS")" || return 1
  tmp=$(mktemp "${LAM_SUDOERS}.tmp.XXXXXX") || return 1
  super_group=$(lam_role_group super-admin) || { rm -f -- "$tmp"; return 1; }
  {
    printf '# Managed by Linux Access Manager. Do not edit manually.\n'
    printf '%%%s ALL=(ALL:ALL) ALL\n' "$super_group"
    while IFS=$'\t' read -r role group description actions; do
      [[ "$role" == super-admin || "$actions" == none || "$actions" == ALL ]] && continue
      commands=()
      while IFS=$'\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { lam_error "Invalid system-service owner in registry."; rm -f -- "$tmp"; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { lam_error "Invalid user-service owner in registry."; rm -f -- "$tmp"; return 1; }
          user_record=$(getent passwd "$owner") || { lam_error "Unknown service owner '$owner' in registry."; rm -f -- "$tmp"; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { lam_error "Invalid service owner UID in registry."; rm -f -- "$tmp"; return 1; }
        else
          lam_error "Invalid service scope in registry."; rm -f -- "$tmp"; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { lam_error "Invalid service unit in registry."; rm -f -- "$tmp"; return 1; }
        IFS=',' read -r -a action_list <<< "$actions"
        for action in "${action_list[@]}"; do
          case "$action" in
            status|restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
            start|stop|reload) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
            *) lam_error "Unsupported action in role '$role'."; rm -f -- "$tmp"; return 1 ;;
          esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done <<< "$registry_rows"
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
\t' read -r scope owner unit; do
        [[ -n "$scope" && -n "$owner" && -n "$unit" ]] || continue
        if [[ "$scope" == system ]]; then
          [[ "$owner" == SYSTEM ]] || { rm -f -- "$tmp"; lam_error "Invalid system-service owner in registry."; return 1; }
        elif [[ "$scope" == user ]]; then
          [[ "$owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || { rm -f -- "$tmp"; lam_error "Invalid user-service owner in registry."; return 1; }
          user_record=$(getent passwd "$owner") || { rm -f -- "$tmp"; lam_error "Unknown service owner '$owner' in registry."; return 1; }
          user_uid=$(cut -d: -f3 <<< "$user_record")
          [[ "$user_uid" =~ ^[0-9]+$ ]] && (( user_uid >= 1000 )) || { rm -f -- "$tmp"; lam_error "Invalid service owner UID in registry."; return 1; }
        else
          rm -f -- "$tmp"; lam_error "Invalid service scope in registry."; return 1
        fi
        [[ "$unit" =~ ^[A-Za-z0-9_.@:-]+\.service$ && "$unit" != *..* ]] || { rm -f -- "$tmp"; lam_error "Invalid service unit in registry."; return 1; }
        case "$actions" in
          status,restart) helper="$LAM_SERVICE_OPERATOR_HELPER" ;;
          *) helper="$LAM_SERVICE_ADMIN_HELPER" ;;
        esac
        IFS=',' read -r -a _lam_action_list <<< "$actions"
        for action in "${_lam_action_list[@]}"; do
          case "$action" in status|start|stop|restart|reload) ;; *) rm -f -- "$tmp"; return 1 ;; esac
          commands+=("$helper $action $scope $owner $unit")
        done
      done < <("$LAM_SERVICE_HELPER" list 2>/dev/null || true)
      if (("${#commands[@]}" > 0)); then
        alias="LAM_ROLE_${role^^}"
        alias="${alias//-/_}"
        local joined
        joined=$(IFS=', '; printf '%s' "${commands[*]}")
        printf '\nCmnd_Alias %s_CMDS = %s\n' "$alias" "$joined"
        printf '%%%s ALL=(root) %s_CMDS\n' "$group" "$alias"
      fi
    done < <(lam_rbac_roles)
    printf '\n# Read-only roles receive no sudo grant from LAM.\n'
  } > "$tmp"
  chmod 0440 "$tmp"
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "candidate validation failed"
    lam_error "Generated sudoers candidate failed validation; active policy was not changed."
    return 1
  fi
  chown root:root "$tmp" && chmod 0440 "$tmp" || { rm -f -- "$tmp"; return 1; }
  printf '%s' "$tmp"
}

lam_rbac_install_candidate() {
  local candidate="$1"
  [[ -f "$candidate" ]] || return 1
  mv -f -- "$candidate" "$LAM_SUDOERS" || return 1
  chown root:root "$LAM_SUDOERS" && chmod 0440 "$LAM_SUDOERS" || return 1
  visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1 || {
    lam_error "Final sudoers validation failed. Check $LAM_SUDOERS immediately."
    lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "FAILED" "post-install validation failed"
    return 1
  }
  lam_audit "SUDOERS_UPDATE" "$LAM_SUDOERS" "SUCCESS"
}

lam_generate_sudoers() {
  local candidate
  candidate=$(lam_rbac_build_sudoers_candidate) || return 1
  lam_rbac_install_candidate "$candidate" || { rm -f -- "$candidate"; return 1; }
}

lam_rbac_initialization_plan() {
  local role group description actions
  printf '%-20s %-30s %s\n' ROLE GROUP ACTION
  printf '%s\n' '--------------------------------------------------------------------------------'
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      if lam_rbac_manifest_record "$group" >/dev/null 2>&1; then
        printf '%-20s %-30s %s\n' "$role" "$group" "Verify existing managed group"
      else
        printf '%-20s %-30s %s\n' "$role" "$group" "CONFLICT: pre-existing/unowned group"
      fi
    else
      printf '%-20s %-30s %s\n' "$role" "$group" "Create group"
    fi
  done < <(lam_rbac_roles)
}

lam_rbac_initialize() {
  local role group description actions gid record old_gid old_role tmp
  local -a created=()
  local manifest_tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; initialization stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  install -d -o root -g root -m 0700 /etc/lam /etc/lam/rbac || return 1
  if [[ -e "$LAM_RBAC_MANIFEST" ]]; then
    lam_rbac_validate_manifest || return 1
    lam_generate_sudoers
    return $?
  fi
  while IFS=$'\t' read -r role group description actions; do
    if getent group "$group" >/dev/null 2>&1; then
      lam_error "Cannot safely adopt pre-existing group '$group'. Review it manually; initialization will not claim external resources."
      return 1
    fi
  done < <(lam_rbac_roles)
  manifest_tmp=$(mktemp /etc/lam/rbac/managed-groups.tsv.XXXXXX) || return 1
  while IFS=$'\t' read -r role group description actions; do
    if ! groupadd "$group"; then
      lam_error "Could not create managed group '$group'; rolling back newly created groups."
      for old_role in "${created[@]}"; do groupdel "$old_role" 2>/dev/null || true; done
      rm -f -- "$manifest_tmp"
      return 1
    fi
    created+=("$group")
    gid=$(getent group "$group" | cut -d: -f3)
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$manifest_tmp"
  done < <(lam_rbac_roles)
  chown root:root "$manifest_tmp" && chmod 0600 "$manifest_tmp" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  mv -f -- "$manifest_tmp" "$LAM_RBAC_MANIFEST" || {
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    rm -f -- "$manifest_tmp"; return 1;
  }
  if ! lam_generate_sudoers; then
    rm -f -- "$LAM_RBAC_MANIFEST"
    for group in "${created[@]}"; do groupdel "$group" 2>/dev/null || true; done
    return 1
  fi
  lam_audit "RBAC_INITIALIZE" "$LAM_RBAC_MANIFEST" "SUCCESS" "created_groups=${#created[@]}"
  lam_success "Managed RBAC initialized. Existing users were not assigned roles."
}

lam_rbac_health_check() {
  local role group description actions gid record status=0 sudo_group members
  if ! lam_rbac_roles >/dev/null; then
    printf '[FAIL] Role registry is missing or invalid.\n'
    return 1
  fi
  printf '%s\n' "RBAC HEALTH CHECK"
  printf '%s\n' '----------------------------------------------'
  if [[ ! -f "$LAM_RBAC_ROLES_FILE" || -L "$LAM_RBAC_ROLES_FILE" || "$(stat -c '%U:%G:%a' "$LAM_RBAC_ROLES_FILE" 2>/dev/null)" != "root:root:644" ]]; then
    printf '[FAIL] Role registry ownership/mode is unsafe. Expected root:root 0644.\n'
    status=1
  else printf '[ OK ] Role registry is root-owned mode 0644.\n'; fi
  if [[ ! -r "$LAM_RBAC_MANIFEST" ]]; then
    printf '[FAIL] Ownership manifest is missing; initialize RBAC first.\n'
    status=1
  else
    if [[ "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Ownership manifest is root-owned mode 0600.\n'
    else printf '[FAIL] Ownership manifest permissions/ownership are unsafe.\n'; status=1; fi
  fi
  while IFS=$'\t' read -r role group description actions; do
    gid=$(getent group "$group" | cut -d: -f3)
    record=$(lam_rbac_manifest_record "$group" 2>/dev/null || true)
    if [[ -z "$gid" ]]; then printf '[FAIL] Missing role group: %s\n' "$group"; status=1
    elif [[ -z "$record" ]]; then printf '[FAIL] Untracked role group: %s\n' "$group"; status=1
    elif [[ "$record" != "$gid"$'\t'"$role" ]]; then printf '[FAIL] Group ownership drift: %s\n' "$group"; status=1
    else printf '[ OK ] Role group: %s (%s)\n' "$group" "$role"; fi
  done < <(lam_rbac_roles)
  if [[ -e "$LAM_SUDOERS" ]]; then
    if [[ "$(stat -c '%U:%G:%a' "$LAM_SUDOERS" 2>/dev/null)" == "root:root:440" ]] && visudo -cf "$LAM_SUDOERS" >/dev/null 2>&1; then
      printf '[ OK ] Managed sudoers is root-owned, mode 0440 and valid.\n'
    else printf '[FAIL] Managed sudoers ownership, mode or syntax is invalid.\n'; status=1; fi
  else printf '[FAIL] Managed sudoers file is missing.\n'; status=1; fi
  if [[ -e /etc/lam/services.tsv ]]; then
    if [[ "$(stat -c '%U:%G:%a' /etc/lam/services.tsv 2>/dev/null)" == "root:root:600" ]]; then
      printf '[ OK ] Service registry is root-owned mode 0600.\n'
    else printf '[FAIL] Service registry permissions/ownership are unsafe.\n'; status=1; fi
  else printf '[WARN] Service registry has not been created yet.\n'; fi
  local username managed_group role_count helper
  while IFS=: read -r username _ _ _ _ _ _; do
    role_count=0
    for managed_group in $(lam_managed_groups); do
      id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group" && ((role_count+=1)) || true
    done
    if (( role_count > 1 )); then
      printf '[FAIL] User %s belongs to %d LAM role groups; reconcile the role assignment.\n' "$username" "$role_count"
      status=1
    fi
  done < <(getent passwd)
  for helper in "$LAM_SERVICE_HELPER" "$LAM_SERVICE_ADMIN_HELPER" "$LAM_SERVICE_OPERATOR_HELPER"; do
    if [[ -f "$helper" && ! -L "$helper" && "$(stat -c '%U:%G:%a' "$helper" 2>/dev/null)" == "root:root:755" ]]; then
      printf '[ OK ] Root-owned service helper: %s\n' "$helper"
    else
      printf '[FAIL] Missing or unsafe service helper: %s\n' "$helper"
      status=1
    fi
  done
  for sudo_group in sudo wheel; do
    members=$(getent group "$sudo_group" | awk -F: '{print $4}')
    [[ -z "$members" ]] || printf '[WARN] External privileged group %s has members: %s\n' "$sudo_group" "$members"
  done
  if (( status == 0 )); then printf '\nResult: PASS (LAM-managed state is internally consistent).\n'
  else printf '\nResult: FAIL (review findings before assigning roles).\n'; fi
  return "$status"
}

lam_rbac_repair() {
  local role group description actions record old_gid old_role gid tmp
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; repair stopped."; return 1; }
  [[ ! -L /etc/lam && ! -L /etc/lam/rbac && ! -L "$LAM_RBAC_MANIFEST" ]] || { lam_error "RBAC metadata path must not be a symlink."; return 1; }
  [[ -r "$LAM_RBAC_MANIFEST" && "$(stat -c '%U:%G:%a' "$LAM_RBAC_MANIFEST" 2>/dev/null)" == "root:root:600" ]] || { lam_error "Cannot repair without a secure ownership manifest."; return 1; }
  tmp=$(mktemp "${LAM_RBAC_MANIFEST}.tmp.XXXXXX") || return 1
  while IFS=$'\t' read -r role group description actions; do
    record=$(lam_rbac_manifest_record "$group") || { lam_error "Untracked group '$group'; refusing automatic adoption."; rm -f "$tmp"; return 1; }
    IFS=$'\t' read -r old_gid old_role <<< "$record"
    [[ "$old_role" == "$role" ]] || { lam_error "Role ownership mismatch for '$group'."; rm -f "$tmp"; return 1; }
    if getent group "$group" >/dev/null 2>&1; then
      gid=$(getent group "$group" | cut -d: -f3)
      if [[ -n "$old_gid" && "$gid" != "$old_gid" ]]; then
        lam_error "Group '$group' exists with a GID that differs from its ownership manifest; refusing to adopt it."
        rm -f "$tmp"; return 1
      fi
    else
      groupadd "$group" || { rm -f "$tmp"; return 1; }
      gid=$(getent group "$group" | cut -d: -f3)
      lam_audit "RBAC_GROUP_REPAIR" "$group" "SUCCESS" "recreated missing managed group"
    fi
    printf '%s\t%s\t%s\n' "$group" "$gid" "$role" >> "$tmp"
  done < <(lam_rbac_roles)
  chown root:root "$tmp" && chmod 0600 "$tmp" && mv -f "$tmp" "$LAM_RBAC_MANIFEST" || { rm -f "$tmp"; return 1; }
  lam_generate_sudoers || return 1
  lam_audit "RBAC_REPAIR" "$LAM_RBAC_MANIFEST" "SUCCESS" "reconciled owned groups and sudoers"
  lam_success "RBAC repair completed. Existing memberships were preserved."
}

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
  (("${#rows[@]}" > 0)) || { lam_warn "No services available for this operation."; return 1; }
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

lam_assign_role() {
  local username="$1" role="$2" group candidate old_group
  local -a old_roles=()
  lam_rbac_roles >/dev/null || { lam_error "Invalid role registry; assignment stopped."; return 1; }
  lam_user_exists "$username" || { lam_warn "User does not exist."; return 1; }
  group=$(lam_role_group "$role") || { lam_warn "Unknown role."; return 1; }
  [[ "$username" != root || "$role" == super-admin ]] || { lam_warn "Refusing to downgrade root."; return 1; }
  lam_rbac_validate_manifest || { lam_warn "Initialize or repair RBAC before assigning roles."; return 1; }
  for old_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$old_group"; then old_roles+=("$old_group"); fi
  done
  candidate=$(lam_rbac_build_sudoers_candidate) || { lam_warn "Role assignment cancelled: candidate sudoers policy failed validation."; return 1; }
  if ! lam_remove_managed_roles "$username" || ! usermod -aG "$group" "$username"; then
    lam_warn "Role update failed; restoring previous LAM role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "membership update failed; rollback attempted"
    return 1
  fi
  if ! lam_rbac_install_candidate "$candidate"; then
    lam_warn "Sudoers installation failed; restoring previous role memberships."
    lam_remove_managed_roles "$username" || true
    for old_group in "${old_roles[@]}"; do usermod -aG "$old_group" "$username" || lam_error "Rollback failed for group $old_group"; done
    rm -f -- "$candidate"
    lam_audit "ROLE_ASSIGNMENT" "$username" "FAILED" "policy install failed; rollback attempted"
    return 1
  fi
  lam_audit "ROLE_ASSIGNMENT" "$username" "SUCCESS" "role=$role group=$group"
  lam_success "Role '$role' assigned to '$username'. User must start a new login session."
  case "$role" in
    readonly|auditor) lam_warn "This role receives no sudo grant from LAM; it does not make the filesystem globally read-only." ;;
    *) lam_warn "LAM-managed privileges do not override external sudoers, privileged groups, capabilities or container-daemon access." ;;
  esac
}

lam_role_status() {
  local role group description actions
  printf '%s\n' "LAM role definitions:"
  while IFS=$'\t' read -r role group description actions; do
    printf '  %-18s %-30s %s\n' "$role" "$group" "$actions"
  done < <(lam_rbac_roles)
  printf '\n%s\n' "Managed role groups:"
  while IFS= read -r group; do getent group "$group" || printf '  MISSING: %s\n' "$group"; done < <(lam_managed_groups)
  printf '\n%s\n' "Managed sudoers file:"
  if [[ -r "$LAM_SUDOERS" ]]; then cat "$LAM_SUDOERS"; else printf 'Not installed.\n'; fi
}

lam_role_menu() {
  local username choice role group description actions
  local -a options=() roles=()
  lam_select_user "Username to assign a role" || { lam_info "Role assignment cancelled."; return 0; }
  username="$SELECTED_USER"
  while IFS=$'\t' read -r role group description actions; do
    roles+=("$role")
    options+=("$role - $description")
  done < <(lam_rbac_roles)
  ui_menu "ASSIGN ROLE: $username" "${options[@]}" || return
  choice=$UI_RESULT
  (( choice >= 0 && choice < ${#roles[@]} )) || return 0
  role="${roles[$choice]}"
  local current_roles="" managed_group
  for managed_group in $(lam_managed_groups); do
    if id -nG "$username" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$managed_group"; then current_roles+="$managed_group "; fi
  done
  printf '\n%s\n' "ROLE ASSIGNMENT REVIEW"
  printf '%s\n' '----------------------------------------------'
  printf '  Username        : %s\n' "$username"
  printf '  Current LAM role: %s\n' "${current_roles:-None}"
  printf '  New role        : %s\n' "$role"
  printf '  Permission      : %s\n' "$(lam_role_description "$role")"
  printf '\nExpected changes: replace existing LAM-managed role membership with the selected role.\n'
  lam_warn "External sudoers rules, sudo/wheel groups, capabilities and container-daemon privileges are not changed."
  lam_confirm "Apply role '$role' to '$username'?" || { lam_info "Role assignment cancelled."; return 0; }
  lam_assign_role "$username" "$role"
}
