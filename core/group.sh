#!/usr/bin/env bash

lam_select_group() {
  local prompt="${1:-Group}" input group gid
  local -a candidates=()\n  local display=""

  while IFS=: read -r group _ gid _; do
    [[ -n "$group" ]] || continue
    candidates+=("$group")
  done < <(getent group)

  if (("${#candidates[@]}" == 0)); then
    lam_warn "No groups found."
    return 1
  fi
  display=$(printf "%-5s %-26s %s\n" "NO." "GROUP" "GID")
  display+=
  [[ -n "$input" ]] || { lam_warn "Group cannot be empty."; return 1; }
  if lam_group_exists "$input"; then
    SELECTED_GROUP="$input"
    return 0
  fi
  if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#candidates[@]} )); then
    SELECTED_GROUP="${candidates[$((input-1))]}"
    return 0
  fi
  lam_warn "Group not found in the displayed list."
  return 1
}
lam_list_groups() {
  printf '%-24s %-8s %s\n' GROUP GID MEMBERS
  printf '%s\n' '--------------------------------------------------------------------------'
  while IFS=: read -r name _ gid members; do
    printf '%-24s %-8s %s\n' "$name" "$gid" "$members"
  done < <(getent group)
}

lam_create_group() {
  local group
  ui_prompt "New group name" group || { lam_info "Group creation cancelled."; return 0; }
  lam_valid_name "$group" || { lam_warn "Invalid group name."; return; }
  ! lam_group_exists "$group" || { lam_warn "Group already exists."; return; }
  groupadd "$group" && { lam_audit "GROUP_CREATE" "$group"; lam_success "Group created."; }
}

lam_add_user_to_group() {
  local username group
  lam_select_user "Username" || { lam_info "Group operation cancelled."; return 0; }
  username="$SELECTED_USER"
  lam_select_group "Group to add user to" || { lam_info "Group operation cancelled."; return 0; }
  group="$SELECTED_GROUP"
  usermod -aG "$group" "$username" && {
    lam_audit "GROUP_ADD_MEMBER" "$username" "SUCCESS" "group=$group"
    lam_success "User added. New membership applies after a new login."
  }
}

lam_remove_user_from_group() {
  local username group primary
  lam_select_user "Username" || { lam_info "Group operation cancelled."; return 0; }
  username="$SELECTED_USER"
  lam_select_group "Group to remove user from" || { lam_info "Group operation cancelled."; return 0; }
  group="$SELECTED_GROUP"
  primary=$(id -gn "$username")
  [[ "$primary" != "$group" ]] || { lam_warn "Cannot remove the primary group with this operation."; return; }
  gpasswd -d "$username" "$group" && {
    lam_audit "GROUP_REMOVE_MEMBER" "$username" "SUCCESS" "group=$group"
    lam_success "Group membership removed if it existed."
  }
}
\n-----------------------------------------------'
  local index=0
  for group in "${candidates[@]}"; do
    gid=$(getent group "$group" | cut -d: -f3)
    display+=$(printf '\n%-5s %-26s %s' "$((index+1))" "$group" "$gid")
    ((index+=1))
  done
  ui_finder "AVAILABLE GROUPS" "$display" 2

  ui_prompt "$prompt (group/number; :q to cancel)" input || return 1
  [[ -n "$input" ]] || { lam_warn "Group cannot be empty."; return 1; }
  if lam_group_exists "$input"; then
    SELECTED_GROUP="$input"
    return 0
  fi
  if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#candidates[@]} )); then
    SELECTED_GROUP="${candidates[$((input-1))]}"
    return 0
  fi
  lam_warn "Group not found in the displayed list."
  return 1
}
lam_list_groups() {
  printf '%-24s %-8s %s\n' GROUP GID MEMBERS
  printf '%s\n' '--------------------------------------------------------------------------'
  while IFS=: read -r name _ gid members; do
    printf '%-24s %-8s %s\n' "$name" "$gid" "$members"
  done < <(getent group)
}

lam_create_group() {
  local group
  ui_prompt "New group name" group || { lam_info "Group creation cancelled."; return 0; }
  lam_valid_name "$group" || { lam_warn "Invalid group name."; return; }
  ! lam_group_exists "$group" || { lam_warn "Group already exists."; return; }
  groupadd "$group" && { lam_audit "GROUP_CREATE" "$group"; lam_success "Group created."; }
}

lam_add_user_to_group() {
  local username group
  lam_select_user "Username" || { lam_info "Group operation cancelled."; return 0; }
  username="$SELECTED_USER"
  lam_select_group "Group to add user to" || { lam_info "Group operation cancelled."; return 0; }
  group="$SELECTED_GROUP"
  usermod -aG "$group" "$username" && {
    lam_audit "GROUP_ADD_MEMBER" "$username" "SUCCESS" "group=$group"
    lam_success "User added. New membership applies after a new login."
  }
}

lam_remove_user_from_group() {
  local username group primary
  lam_select_user "Username" || { lam_info "Group operation cancelled."; return 0; }
  username="$SELECTED_USER"
  lam_select_group "Group to remove user from" || { lam_info "Group operation cancelled."; return 0; }
  group="$SELECTED_GROUP"
  primary=$(id -gn "$username")
  [[ "$primary" != "$group" ]] || { lam_warn "Cannot remove the primary group with this operation."; return; }
  gpasswd -d "$username" "$group" && {
    lam_audit "GROUP_REMOVE_MEMBER" "$username" "SUCCESS" "group=$group"
    lam_success "Group membership removed if it existed."
  }
}
