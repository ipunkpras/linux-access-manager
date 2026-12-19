#!/usr/bin/env bash

lam_select_user() {
  local prompt="${1:-Username}" input username min uid gecos home shell
  local -a candidates=()

  min=$(lam_uid_min)
  while IFS=: read -r username _ uid _ gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    (( uid >= min )) || continue
    candidates+=("$username")
  done < <(getent passwd)

  printf '\\n%s\\n' "Available users:"
  if (("${#candidates[@]}" == 0)); then
    lam_warn "No regular user accounts found (UID_MIN=$min)."
    return 1
  fi

  printf '%-5s %-22s %s\\n' "NO." "USERNAME" "FULL NAME"
  printf '%s\\n' '-----------------------------------------------'
  local index=0
  for username in "${candidates[@]}"; do
    gecos=$(getent passwd "$username" | cut -d: -f5 | cut -d, -f1)
    printf '%-5s %-22s %s\\n' "$((index+1))" "$username" "$gecos"
    ((index+=1))
  done

  ui_prompt "$prompt (enter username or number)" input
  [[ -n "$input" ]] || { lam_warn "Username cannot be empty."; return 1; }

  # Prefer an exact username match; otherwise interpret numeric input as a list index.
  if lam_user_exists "$input"; then
    SELECTED_USER="$input"
    return 0
  fi
  if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#candidates[@]} )); then
    SELECTED_USER="${candidates[$((input-1))]}"
    return 0
  fi

  lam_warn "User '$input' does not exist or is not in the displayed list."
  return 1
}

lam_list_users() {
  local min username uid gid gecos home shell primary
  min=$(lam_uid_min)
  printf '%-20s %-7s %-18s %-25s %s\n' USER UID PRIMARY_GROUP HOME SHELL
  printf '%s\n' '------------------------------------------------------------------------------------------------'
  while IFS=: read -r username _ uid gid gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    (( uid >= min )) || continue
    primary=$(getent group "$gid" | cut -d: -f1)
    printf '%-20s %-7s %-18s %-25s %s\n' "$username" "$uid" "${primary:-$gid}" "$home" "$shell"
  done < <(getent passwd)
}

lam_review_user() {
  local username
  lam_select_user "Username to review" || return
  username="$SELECTED_USER"
  printf '\n%s\n' "Account record:"
  getent passwd "$username"
  printf '\n%s\n' "UID/GID/group membership:"
  id "$username"
  printf '\n%s\n' "Password status:"
  passwd -S "$username" 2>/dev/null || true
  printf '\n%s\n' "Sudo privileges (best effort):"
  if lam_have sudo; then sudo -l -U "$username" 2>&1 || true; else printf 'sudo is not installed.\n'; fi
  lam_audit "USER_REVIEW" "$username"
}

lam_create_user() {
  local username fullname shell home_choice
  local -a args
  ui_prompt "Username" username
  lam_valid_name "$username" || { lam_warn "Invalid username format."; return; }
  ! lam_user_exists "$username" || { lam_warn "User already exists."; return; }
  ui_prompt "Full name (optional)" fullname
  ui_prompt "Login shell [/bin/bash]" shell
  shell="${shell:-/bin/bash}"
  [[ -x "$shell" ]] || { lam_warn "Shell is not executable or does not exist."; return; }
  ui_prompt "Create home directory? [Y/n]" home_choice
  if [[ "$home_choice" =~ ^[Nn]$ ]]; then args=(-M -s "$shell"); else args=(-m -s "$shell"); fi
  [[ -z "$fullname" ]] || args+=(-c "$fullname")

  if ! useradd "${args[@]}" "$username"; then
    lam_audit "USER_CREATE" "$username" "FAILED" "useradd failed"
    lam_error "User creation failed."
    return
  fi

  printf '\n'
  if passwd "$username"; then
    lam_audit "USER_CREATE" "$username" "SUCCESS"
    lam_success "User '$username' created."
  else
    passwd -l "$username" >/dev/null 2>&1 || true
    lam_audit "USER_CREATE" "$username" "PARTIAL" "password setup failed; account locked"
    lam_warn "User exists but password setup failed; account was locked."
  fi
}

lam_edit_user() {
  local username choice value
  lam_select_user "Username to edit" || return
  username="$SELECTED_USER"
  ui_menu "EDIT USER: $username" \
    "Change full name/comment" \
    "Change login shell" \
    "Change password" \
    "Lock account" \
    "Unlock account" || return
  choice=$UI_RESULT
  case "$choice" in
    0)
      ui_prompt "New full name/comment" value
      usermod -c "$value" "$username" && { lam_audit "USER_EDIT_COMMENT" "$username"; lam_success "Comment updated."; }
      ;;
    1)
      ui_prompt "New shell path" value
      [[ -x "$value" ]] || { lam_warn "Invalid shell."; return; }
      usermod -s "$value" "$username" && { lam_audit "USER_EDIT_SHELL" "$username"; lam_success "Shell updated."; }
      ;;
    2) passwd "$username" && lam_audit "USER_PASSWORD_CHANGE" "$username" ;;
    3) passwd -l "$username" && { lam_audit "USER_LOCK" "$username"; lam_success "Account locked."; } ;;
    4) passwd -u "$username" && { lam_audit "USER_UNLOCK" "$username"; lam_success "Account unlocked."; } ;;
  esac
}

lam_delete_user() {
  local username choice
  lam_select_user "Username to delete" || return
  username="$SELECTED_USER"
  [[ "$username" != root ]] || { lam_warn "Refusing to delete root."; return; }
  printf '\n'
  getent passwd "$username"
  id "$username"
  lam_confirm "Permanently delete user '$username'?" || { lam_info "Cancelled."; return; }
  ui_menu "HOME DIRECTORY" "Keep home directory" "Delete home directory and mail spool" || return
  choice=$UI_RESULT
  if (( choice == 1 )); then
    userdel -r "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  else
    userdel "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  fi
  lam_audit "USER_DELETE" "$username" "SUCCESS" "remove_home=$((choice == 1))"
  lam_success "User deleted. Files outside the home directory are not removed."
}
