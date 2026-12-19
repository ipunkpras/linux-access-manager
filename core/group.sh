#!/usr/bin/env bash

lam_list_groups() {
  printf '%-24s %-8s %s\n' GROUP GID MEMBERS
  printf '%s\n' '--------------------------------------------------------------------------'
  while IFS=: read -r name _ gid members; do
    printf '%-24s %-8s %s\n' "$name" "$gid" "$members"
  done < <(getent group)
}

lam_create_group() {
  local group
  ui_prompt "New group name" group
  lam_valid_name "$group" || { lam_warn "Invalid group name."; return; }
  ! lam_group_exists "$group" || { lam_warn "Group already exists."; return; }
  groupadd "$group" && { lam_audit "GROUP_CREATE" "$group"; lam_success "Group created."; }
}

lam_add_user_to_group() {
  local username group
  lam_select_user "Username" || return
  username="$SELECTED_USER"
  ui_prompt "Existing group name" group
  lam_group_exists "$group" || { lam_warn "Group does not exist."; return; }
  usermod -aG "$group" "$username" && {
    lam_audit "GROUP_ADD_MEMBER" "$username" "SUCCESS" "group=$group"
    lam_success "User added. New membership applies after a new login."
  }
}

lam_remove_user_from_group() {
  local username group primary
  lam_select_user "Username" || return
  username="$SELECTED_USER"
  ui_prompt "Group name to remove" group
  lam_group_exists "$group" || { lam_warn "Group does not exist."; return; }
  primary=$(id -gn "$username")
  [[ "$primary" != "$group" ]] || { lam_warn "Cannot remove the primary group with this operation."; return; }
  gpasswd -d "$username" "$group" && {
    lam_audit "GROUP_REMOVE_MEMBER" "$username" "SUCCESS" "group=$group"
    lam_success "Group membership removed if it existed."
  }
}
