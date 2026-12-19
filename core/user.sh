#!/usr/bin/env bash

lam_select_user() {
  local prompt="${1:-Username}" input username min uid gecos home shell display=""
  local -a candidates=()

  min=$(lam_uid_min)
  while IFS=: read -r username _ uid _ gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    (( uid >= min )) || continue
    [[ "$shell" != */nologin && "$shell" != */false ]] || continue
    candidates+=("$username")
  done < <(getent passwd)

  if (("${#candidates[@]}" == 0)); then
    lam_warn "No regular user accounts found (UID_MIN=$min)."
    return 1
  fi

  display=$(printf '%-5s %-22s %s\n' "NO." "USERNAME" "FULL NAME")
  display+=$'\n-----------------------------------------------'
  local index=0
  for username in "${candidates[@]}"; do
    gecos=$(getent passwd "$username" | cut -d: -f5 | cut -d, -f1)
    display+=$(printf '\n%-5s %-22s %s' "$((index+1))" "$username" "$gecos")
    ((index+=1))
  done
  ui_finder "AVAILABLE USERS" "$display" 2

  ui_prompt "$prompt (username/number; :q to cancel)" input || return 1
  [[ -n "$input" ]] || { lam_warn "Username cannot be empty."; return 1; }

  for username in "${candidates[@]}"; do
    if [[ "$input" == "$username" ]]; then
      SELECTED_USER="$username"
      return 0
    fi
  done
  if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#candidates[@]} )); then
    SELECTED_USER="${candidates[$((input-1))]}"
    return 0
  fi

  lam_warn "User '$input' does not exist or is not in the displayed list."
  return 1
}


lam_is_protected_account() {
  local username="$1" uid
  uid=$(getent passwd "$username" | cut -d: -f3)
  [[ "$uid" == "0" || "$uid" == "65534" ]] && return 0
  case "$username" in
    root|nobody|daemon|bin|sys|sync|shutdown|halt|man|lp|mail|news|uucp|proxy|www-data|backup|list|irc|gnats|_apt)
      return 0 ;;
  esac
  return 1
}

lam_account_category() {
  local username="$1" uid="$2" shell="$3" min
  min=$(lam_uid_min)
  if lam_is_protected_account "$username"; then
    printf 'PROTECTED'
  elif (( uid < min )); then
    printf 'SYSTEM'
  elif [[ "$shell" == */nologin || "$shell" == */false ]]; then
    printf 'SERVICE'
  else
    printf 'REGULAR'
  fi
}

lam_list_accounts() {
  local mode="${1:-all}" username uid gid gecos home shell category primary
  printf '%-20s %-7s %-18s %-10s %-25s %s\n' USER UID PRIMARY_GROUP CATEGORY HOME SHELL
  printf '%s\n' '---------------------------------------------------------------------------------------------------------------'
  while IFS=: read -r username _ uid gid gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    category=$(lam_account_category "$username" "$uid" "$shell")
    case "$mode" in
      regular) [[ "$category" == REGULAR ]] || continue ;;
      system) [[ "$category" == SYSTEM || "$category" == SERVICE || "$category" == PROTECTED ]] || continue ;;
      all) ;;
      *) lam_warn "Unknown account-list mode: $mode"; return 1 ;;
    esac
    primary=$(getent group "$gid" | cut -d: -f1)
    printf '%-20s %-7s %-18s %-10s %-25s %s\n' "$username" "$uid" "${primary:-$gid}" "$category" "$home" "$shell"
  done < <(getent passwd)
}

lam_list_regular_users() { lam_list_accounts regular; }
lam_list_system_accounts() { lam_list_accounts system; }
lam_list_all_accounts() { lam_list_accounts all; }

lam_list_users() { lam_list_regular_users; }

lam_review_user() {
  local username record uid gid gecos home shell groups password_line password_state
  local chage_output sudo_output findings=0 group
  local -a group_array=()
  lam_select_user "Username to review" || { lam_info "Review cancelled."; return 0; }
  username="$SELECTED_USER"
  record=$(getent passwd "$username") || { lam_warn "User record is no longer available."; return 0; }
  IFS=: read -r _ _ uid gid gecos home shell <<< "$record"
  groups=$(id -nG "$username" 2>/dev/null || true)
  read -r -a group_array <<< "$groups"
  password_line=$(passwd -S "$username" 2>/dev/null || true)
  password_state=$(awk '{print $2}' <<< "$password_line")
  chage_output=$(chage -l "$username" 2>/dev/null || true)
  sudo_output=$(sudo -l -U "$username" 2>&1 || true)

  printf '\n%s\n' "USER SECURITY REVIEW"
  printf '%s\n' '================================================'
  printf '\n%s\n' "IDENTITY"
  printf '  Username       : %s\n' "$username"
  printf '  UID            : %s\n' "$uid"
  printf '  Primary Group  : %s (%s)\n' "$(getent group "$gid" | cut -d: -f1)" "$gid"
  printf '  Full Name      : %s\n' "${gecos%%,*}"
  printf '  Home Directory : %s\n' "$home"
  printf '  Login Shell    : %s\n' "$shell"

  local account_expiry expiry_state expiry_epoch today_epoch shell_state key_count sshd_pam sshd_pubkey sshd_password
  account_expiry=$(LC_ALL=C chage -l "$username" 2>/dev/null | sed -n 's/^Account expires[[:space:]]*:[[:space:]]*//p' | head -n1)
  expiry_state="UNKNOWN"
  if [[ "$account_expiry" =~ ^never$ ]]; then
    expiry_state="NEVER"
  elif [[ -n "$account_expiry" ]] && expiry_epoch=$(date -d "$account_expiry" +%s 2>/dev/null) && today_epoch=$(date -d today +%s); then
    if (( expiry_epoch < today_epoch )); then expiry_state="EXPIRED"; else expiry_state="ACTIVE"; fi
  fi
  if [[ "$shell" == */nologin || "$shell" == */false ]]; then shell_state="NON-INTERACTIVE"; else shell_state="INTERACTIVE"; fi

  printf '\n%s\n' "ACCOUNT STATUS"
  case "$expiry_state" in
    EXPIRED) printf '  Account        : DISABLED (account expired)\n' ;;
    ACTIVE|NEVER) printf '  Account        : ACTIVE\n' ;;
    *) printf '  Account        : UNKNOWN (could not determine expiry)\n' ;;
  esac
  case "$password_state" in
    L) printf '  Password       : LOCKED (password authentication disabled)\n' ;;
    NP) printf '  Password       : NO PASSWORD SET\n' ;;
    P) printf '  Password       : SET\n' ;;
    *) printf '  Password       : UNKNOWN (%s)\n' "${password_state:-unavailable}" ;;
  esac
  printf '  Account Expiry : %s\n' "${account_expiry:-unknown}"
  printf '  Login Shell    : %s\n' "$shell_state"
  if [[ -n "$chage_output" ]]; then while IFS= read -r line; do printf '  %s\n' "$line"; done <<< "$chage_output"; fi

  printf '\n%s\n' "SSH ACCESS INDICATORS"
  if [[ "$expiry_state" == EXPIRED || "$shell_state" == NON-INTERACTIVE ]]; then
    printf '  Account Gate   : EXPIRED or non-interactive shell; SSH login is blocked/restricted by account policy\n'
  elif [[ "$expiry_state" == ACTIVE || "$expiry_state" == NEVER ]]; then
    printf '  Account Gate   : NOT EXPIRED; effective SSH access still depends on sshd/PAM policy\n'
  else printf '  Account Gate   : UNKNOWN\n'; fi
  key_count=0
  if [[ -n "$home" && -d "$home/.ssh" ]]; then key_count=$(find "$home/.ssh" -maxdepth 1 -type f -name 'authorized_keys*' -readable -exec cat {} + 2>/dev/null | awk 'NF && $1 !~ /^#/ {n++} END {print n+0}'); fi
  printf '  Authorized Keys: %s readable key(s) detected\n' "$key_count"
  if lam_have sshd; then
    sshd_pam=$(sshd -T 2>/dev/null | awk '$1=="usepam"{print $2;exit}')
    sshd_pubkey=$(sshd -T 2>/dev/null | awk '$1=="pubkeyauthentication"{print $2;exit}')
    sshd_password=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2;exit}')
    printf '  sshd UsePAM    : %s\n' "${sshd_pam:-unknown}"
    printf '  Pubkey Auth    : %s\n' "${sshd_pubkey:-unknown}"
    printf '  Password Auth  : %s\n' "${sshd_password:-unknown}"
  else printf '  sshd Config    : unavailable\n'; fi
  printf '\n%s\n' "GROUP MEMBERSHIP"
  printf '  [PRIMARY] %s\n' "$(getent group "$gid" | cut -d: -f1)"
  for group in "${group_array[@]}"; do
    [[ "$group" == "$(getent group "$gid" | cut -d: -f1)" ]] && continue
    printf '  [MEMBER]  %s\n' "$group"
  done

  printf '\n%s\n' "SUDO PRIVILEGES (BEST EFFORT)"
  if lam_have sudo; then
    printf '%s\n' "$sudo_output" | sed 's/^/  /'
  else
    printf '  sudo is not installed.\n'
  fi

  printf '\n%s\n' "SECURITY FINDINGS"
  for group in $groups; do
    case "$group" in
      sudo|wheel|lam-super-admins)
        printf '  [WARN] Privileged group membership: %s\n' "$group"
        ((findings+=1))
        ;;
      adm|systemd-journal)
        printf '  [WARN] Read access to system logs may be available via group: %s\n' "$group"
        ((findings+=1))
        ;;
      docker|lxd|libvirt)
        printf '  [HIGH] Group %s may provide powerful daemon/host-level access.\n' "$group"
        ((findings+=1))
        ;;
    esac
  done
  if [[ "$password_state" == L ]]; then
    printf '  [INFO] Password hash is locked; this alone does not guarantee SSH-key access is blocked.\n'
  elif [[ "$password_state" == NP ]]; then
    printf '  [WARN] No password is set.\n'
    ((findings+=1))
  fi
  if grep -qiE 'NOPASSWD:|may run the following commands' <<< "$sudo_output"; then
    if grep -q 'NOPASSWD:' <<< "$sudo_output"; then
      printf '  [WARN] Sudo policy includes NOPASSWD command access; inspect every allowed command/script.\n'
    else
      printf '  [INFO] Sudo privileges are present; review the command list above.\n'
    fi
    ((findings+=1))
  fi
  if [[ -n "$home" && -d "$home/.ssh" ]]; then
    local key_count
    key_count=$(find "$home/.ssh" -maxdepth 1 -type f -name 'authorized_keys*' -readable -exec cat {} + 2>/dev/null | awk 'NF && $1 !~ /^#/ {n++} END {print n+0}')
    printf '  [INFO] Readable authorized SSH public keys detected: %s\n' "$key_count"
  fi
  if (( findings == 0 )); then
    printf '  [OK] No findings from the limited checks performed.\n'
  fi
  printf '\n%s\n' "================================================"
  printf '  Assessment: %s\n' "$([[ $findings -gt 0 ]] && printf 'REVIEW REQUIRED (%s finding(s))' "$findings" || printf 'NO FINDINGS DETECTED')"
  printf '%s\n' "Note: This is a best-effort review, not a complete privilege or login-path audit."
  lam_audit "USER_REVIEW" "$username" "SUCCESS" || lam_warn "Could not write audit event."
  return 0
}
lam_create_user() {
  local username fullname shell home_choice
  local -a args
  ui_prompt "Username" username || { lam_info "User creation cancelled."; return 0; }
  lam_valid_name "$username" || { lam_warn "Invalid username format."; return; }
  ! lam_user_exists "$username" || { lam_warn "User already exists."; return; }
  ui_prompt "Full name (optional)" fullname || { lam_info "User creation cancelled."; return 0; }
  ui_prompt "Login shell [/bin/bash]" shell || { lam_info "User creation cancelled."; return 0; }
  shell="${shell:-/bin/bash}"
  [[ -x "$shell" ]] || { lam_warn "Shell is not executable or does not exist."; return; }
  ui_prompt "Create home directory? [Y/n]" home_choice || { lam_info "User creation cancelled."; return 0; }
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
  lam_select_user "Username to edit" || { lam_info "Edit cancelled."; return 0; }
  username="$SELECTED_USER"
  ui_menu "EDIT USER: $username" \
    "Change full name/comment" \
    "Change login shell" \
    "Change password" \
    "Lock password" \
    "Unlock password" \
    "Disable account (expire immediately)" \
    "Enable account (set expiry)" || return
  choice=$UI_RESULT
  case "$choice" in
    0)
      ui_prompt "New full name/comment" value || { lam_info "Edit cancelled."; return 0; }
      usermod -c "$value" "$username" && { lam_audit "USER_EDIT_COMMENT" "$username"; lam_success "Comment updated."; }
      ;;
    1)
      ui_prompt "New shell path" value || { lam_info "Edit cancelled."; return 0; }
      [[ -x "$value" ]] || { lam_warn "Invalid shell."; return; }
      usermod -s "$value" "$username" && { lam_audit "USER_EDIT_SHELL" "$username"; lam_success "Shell updated."; }
      ;;
    2) passwd "$username" && lam_audit "USER_PASSWORD_CHANGE" "$username" ;;
    3)
      if passwd -l "$username"; then
        lam_audit "USER_PASSWORD_LOCK" "$username" "SUCCESS"
        lam_success "Password locked. SSH public-key access may still be possible."
      else lam_audit "USER_PASSWORD_LOCK" "$username" "FAILED"; lam_error "Could not lock password."; fi
      ;;
    4)
      if passwd -u "$username"; then
        lam_audit "USER_PASSWORD_UNLOCK" "$username" "SUCCESS"
        lam_success "Password unlocked. Account expiry is unchanged."
      else lam_audit "USER_PASSWORD_UNLOCK" "$username" "FAILED"; lam_error "Could not unlock password."; fi
      ;;
    5)
      lam_confirm "Disable '$username' by expiring the account immediately? Password hash and shell are not modified." || return 0
      if usermod --expiredate 1 "$username"; then
        lam_audit "USER_ACCOUNT_DISABLE" "$username" "SUCCESS"
        lam_success "Account expiry set to the past. Verify effective SSH/PAM policy."
      else lam_audit "USER_ACCOUNT_DISABLE" "$username" "FAILED"; lam_error "Could not disable account."; fi
      ;;
    6)
      ui_prompt "Expiry date YYYY-MM-DD or 'never'" value || return 0
      if [[ "$value" == "never" ]]; then
        lam_confirm "Set account expiry to never?" || return 0
        if usermod --expiredate "" "$username"; then
          lam_audit "USER_ACCOUNT_ENABLE" "$username" "SUCCESS" "expiry=never"
          lam_success "Account expiry cleared. Password lock state was not changed."
        else lam_audit "USER_ACCOUNT_ENABLE" "$username" "FAILED"; lam_error "Could not update account expiry."; fi
      elif [[ "$value" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$value" >/dev/null 2>&1; then
        if usermod --expiredate "$value" "$username"; then
          lam_audit "USER_ACCOUNT_ENABLE" "$username" "SUCCESS" "expiry=$value"
          lam_success "Account expiry updated. Password lock state was not changed."
        else lam_audit "USER_ACCOUNT_ENABLE" "$username" "FAILED"; lam_error "Could not update account expiry."; fi
      else lam_warn "Invalid expiry date. Use YYYY-MM-DD or never."; return 1; fi
      ;;
  esac
}

lam_delete_user() {
  local username choice
  lam_select_user "Username to delete" || { lam_info "Delete cancelled."; return 0; }
  username="$SELECTED_USER"
  if lam_is_protected_account "$username"; then
    lam_error "Refusing to delete protected system account '$username'."
    lam_audit "USER_DELETE" "$username" "BLOCKED" "protected account"
    return 0
  fi
  local selected_record selected_uid selected_shell category
  selected_record=$(getent passwd "$username") || { lam_warn "User no longer exists."; return 0; }
  IFS=: read -r _ _ selected_uid _ _ _ selected_shell <<< "$selected_record"
  category=$(lam_account_category "$username" "$selected_uid" "$selected_shell")
  if [[ "$category" == SERVICE || "$category" == SYSTEM ]]; then
    lam_warn "This account is classified as $category. Deleting system/service accounts can break services."
    lam_confirm "Are you absolutely sure you want to continue?" || { lam_info "Cancelled."; return 0; }
  fi
  printf '\n'
  getent passwd "$username"
  id "$username"
  lam_confirm "Permanently delete user '$username'?" || { lam_info "Cancelled."; return; }
  ui_menu "HOME DIRECTORY" "Keep home directory" "Delete home directory and mail spool" || return 0
  choice=$UI_RESULT
  if (( choice == 1 )); then
    userdel -r "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  else
    userdel "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  fi
  lam_audit "USER_DELETE" "$username" "SUCCESS" "remove_home=$((choice == 1))"
  lam_success "User deleted. Files outside the home directory are not removed."
}
lam_select_user() {
  local prompt="${1:-Username}" input username min uid gecos home shell display=""
  local -a candidates=()

  min=$(lam_uid_min)
  while IFS=: read -r username _ uid _ gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    (( uid >= min )) || continue
    [[ "$shell" != */nologin && "$shell" != */false ]] || continue
    candidates+=("$username")
  done < <(getent passwd)

  if (("${#candidates[@]}" == 0)); then
    lam_warn "No regular user accounts found (UID_MIN=$min)."
    return 1
  fi

  display=$(printf '%-5s %-22s %s\n' "NO." "USERNAME" "FULL NAME")
  display+=
  for username in "${candidates[@]}"; do
    gecos=$(getent passwd "$username" | cut -d: -f5 | cut -d, -f1)
    display+=$(printf '\n%-5s %-22s %s' "$((index+1))" "$username" "$gecos")
    ((index+=1))
  done
  ui_finder "AVAILABLE USERS" "$display" 2

  ui_prompt "$prompt (username/number; :q to cancel)" input || return 1
  [[ -n "$input" ]] || { lam_warn "Username cannot be empty."; return 1; }

  # Exact matches are accepted only when present in the displayed candidate list.
  for username in "${candidates[@]}"; do
    if [[ "$input" == "$username" ]]; then
      SELECTED_USER="$username"
      return 0
    fi
  done
  if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#candidates[@]} )); then
    SELECTED_USER="${candidates[$((input-1))]}"
    return 0
  fi

  lam_warn "User '$input' does not exist or is not in the displayed list."
  return 1
}


lam_is_protected_account() {
  local username="$1" uid
  uid=$(getent passwd "$username" | cut -d: -f3)
  [[ "$uid" == "0" || "$uid" == "65534" ]] && return 0
  case "$username" in
    root|nobody|daemon|bin|sys|sync|shutdown|halt|man|lp|mail|news|uucp|proxy|www-data|backup|list|irc|gnats|_apt)
      return 0 ;;
  esac
  return 1
}

lam_account_category() {
  local username="$1" uid="$2" shell="$3" min
  min=$(lam_uid_min)
  if lam_is_protected_account "$username"; then
    printf 'PROTECTED'
  elif (( uid < min )); then
    printf 'SYSTEM'
  elif [[ "$shell" == */nologin || "$shell" == */false ]]; then
    printf 'SERVICE'
  else
    printf 'REGULAR'
  fi
}

lam_list_accounts() {
  local mode="${1:-all}" username uid gid gecos home shell category primary
  printf '%-20s %-7s %-18s %-10s %-25s %s\n' USER UID PRIMARY_GROUP CATEGORY HOME SHELL
  printf '%s\n' '---------------------------------------------------------------------------------------------------------------'
  while IFS=: read -r username _ uid gid gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    category=$(lam_account_category "$username" "$uid" "$shell")
    case "$mode" in
      regular) [[ "$category" == REGULAR ]] || continue ;;
      system) [[ "$category" == SYSTEM || "$category" == SERVICE || "$category" == PROTECTED ]] || continue ;;
      all) ;;
      *) lam_warn "Unknown account-list mode: $mode"; return 1 ;;
    esac
    primary=$(getent group "$gid" | cut -d: -f1)
    printf '%-20s %-7s %-18s %-10s %-25s %s\n' "$username" "$uid" "${primary:-$gid}" "$category" "$home" "$shell"
  done < <(getent passwd)
}

lam_list_regular_users() { lam_list_accounts regular; }
lam_list_system_accounts() { lam_list_accounts system; }
lam_list_all_accounts() { lam_list_accounts all; }

lam_list_users() { lam_list_regular_users; }

lam_review_user() {
  local username record uid gid gecos home shell groups password_line password_state
  local chage_output sudo_output findings=0 group
  local -a group_array=()
  lam_select_user "Username to review" || { lam_info "Review cancelled."; return 0; }
  username="$SELECTED_USER"
  record=$(getent passwd "$username") || { lam_warn "User record is no longer available."; return 0; }
  IFS=: read -r _ _ uid gid gecos home shell <<< "$record"
  groups=$(id -nG "$username" 2>/dev/null || true)
  read -r -a group_array <<< "$groups"
  password_line=$(passwd -S "$username" 2>/dev/null || true)
  password_state=$(awk '{print $2}' <<< "$password_line")
  chage_output=$(chage -l "$username" 2>/dev/null || true)
  sudo_output=$(sudo -l -U "$username" 2>&1 || true)

  printf '\n%s\n' "USER SECURITY REVIEW"
  printf '%s\n' '================================================'
  printf '\n%s\n' "IDENTITY"
  printf '  Username       : %s\n' "$username"
  printf '  UID            : %s\n' "$uid"
  printf '  Primary Group  : %s (%s)\n' "$(getent group "$gid" | cut -d: -f1)" "$gid"
  printf '  Full Name      : %s\n' "${gecos%%,*}"
  printf '  Home Directory : %s\n' "$home"
  printf '  Login Shell    : %s\n' "$shell"

  local account_expiry expiry_state expiry_epoch today_epoch shell_state key_count sshd_pam sshd_pubkey sshd_password
  account_expiry=$(LC_ALL=C chage -l "$username" 2>/dev/null | sed -n 's/^Account expires[[:space:]]*:[[:space:]]*//p' | head -n1)
  expiry_state="UNKNOWN"
  if [[ "$account_expiry" =~ ^never$ ]]; then
    expiry_state="NEVER"
  elif [[ -n "$account_expiry" ]] && expiry_epoch=$(date -d "$account_expiry" +%s 2>/dev/null) && today_epoch=$(date -d today +%s); then
    if (( expiry_epoch < today_epoch )); then expiry_state="EXPIRED"; else expiry_state="ACTIVE"; fi
  fi
  if [[ "$shell" == */nologin || "$shell" == */false ]]; then shell_state="NON-INTERACTIVE"; else shell_state="INTERACTIVE"; fi

  printf '\n%s\n' "ACCOUNT STATUS"
  case "$expiry_state" in
    EXPIRED) printf '  Account        : DISABLED (account expired)\n' ;;
    ACTIVE|NEVER) printf '  Account        : ACTIVE\n' ;;
    *) printf '  Account        : UNKNOWN (could not determine expiry)\n' ;;
  esac
  case "$password_state" in
    L) printf '  Password       : LOCKED (password authentication disabled)\n' ;;
    NP) printf '  Password       : NO PASSWORD SET\n' ;;
    P) printf '  Password       : SET\n' ;;
    *) printf '  Password       : UNKNOWN (%s)\n' "${password_state:-unavailable}" ;;
  esac
  printf '  Account Expiry : %s\n' "${account_expiry:-unknown}"
  printf '  Login Shell    : %s\n' "$shell_state"
  if [[ -n "$chage_output" ]]; then while IFS= read -r line; do printf '  %s\n' "$line"; done <<< "$chage_output"; fi

  printf '\n%s\n' "SSH ACCESS INDICATORS"
  if [[ "$expiry_state" == EXPIRED || "$shell_state" == NON-INTERACTIVE ]]; then
    printf '  Account Gate   : EXPIRED or non-interactive shell; SSH login is blocked/restricted by account policy\n'
  elif [[ "$expiry_state" == ACTIVE || "$expiry_state" == NEVER ]]; then
    printf '  Account Gate   : NOT EXPIRED; effective SSH access still depends on sshd/PAM policy\n'
  else printf '  Account Gate   : UNKNOWN\n'; fi
  key_count=0
  if [[ -n "$home" && -d "$home/.ssh" ]]; then key_count=$(find "$home/.ssh" -maxdepth 1 -type f -name 'authorized_keys*' -readable -exec cat {} + 2>/dev/null | awk 'NF && $1 !~ /^#/ {n++} END {print n+0}'); fi
  printf '  Authorized Keys: %s readable key(s) detected\n' "$key_count"
  if lam_have sshd; then
    sshd_pam=$(sshd -T 2>/dev/null | awk '$1=="usepam"{print $2;exit}')
    sshd_pubkey=$(sshd -T 2>/dev/null | awk '$1=="pubkeyauthentication"{print $2;exit}')
    sshd_password=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2;exit}')
    printf '  sshd UsePAM    : %s\n' "${sshd_pam:-unknown}"
    printf '  Pubkey Auth    : %s\n' "${sshd_pubkey:-unknown}"
    printf '  Password Auth  : %s\n' "${sshd_password:-unknown}"
  else printf '  sshd Config    : unavailable\n'; fi
  printf '\n%s\n' "GROUP MEMBERSHIP"
  printf '  [PRIMARY] %s\n' "$(getent group "$gid" | cut -d: -f1)"
  for group in "${group_array[@]}"; do
    [[ "$group" == "$(getent group "$gid" | cut -d: -f1)" ]] && continue
    printf '  [MEMBER]  %s\n' "$group"
  done

  printf '\n%s\n' "SUDO PRIVILEGES (BEST EFFORT)"
  if lam_have sudo; then
    printf '%s\n' "$sudo_output" | sed 's/^/  /'
  else
    printf '  sudo is not installed.\n'
  fi

  printf '\n%s\n' "SECURITY FINDINGS"
  for group in $groups; do
    case "$group" in
      sudo|wheel|lam-super-admins)
        printf '  [WARN] Privileged group membership: %s\n' "$group"
        ((findings+=1))
        ;;
      adm|systemd-journal)
        printf '  [WARN] Read access to system logs may be available via group: %s\n' "$group"
        ((findings+=1))
        ;;
      docker|lxd|libvirt)
        printf '  [HIGH] Group %s may provide powerful daemon/host-level access.\n' "$group"
        ((findings+=1))
        ;;
    esac
  done
  if [[ "$password_state" == L ]]; then
    printf '  [INFO] Password hash is locked; this alone does not guarantee SSH-key access is blocked.\n'
  elif [[ "$password_state" == NP ]]; then
    printf '  [WARN] No password is set.\n'
    ((findings+=1))
  fi
  if grep -qiE 'NOPASSWD:|may run the following commands' <<< "$sudo_output"; then
    if grep -q 'NOPASSWD:' <<< "$sudo_output"; then
      printf '  [WARN] Sudo policy includes NOPASSWD command access; inspect every allowed command/script.\n'
    else
      printf '  [INFO] Sudo privileges are present; review the command list above.\n'
    fi
    ((findings+=1))
  fi
  if [[ -n "$home" && -d "$home/.ssh" ]]; then
    local key_count
    key_count=$(find "$home/.ssh" -maxdepth 1 -type f -name 'authorized_keys*' -readable -exec cat {} + 2>/dev/null | awk 'NF && $1 !~ /^#/ {n++} END {print n+0}')
    printf '  [INFO] Readable authorized SSH public keys detected: %s\n' "$key_count"
  fi
  if (( findings == 0 )); then
    printf '  [OK] No findings from the limited checks performed.\n'
  fi
  printf '\n%s\n' "================================================"
  printf '  Assessment: %s\n' "$([[ $findings -gt 0 ]] && printf 'REVIEW REQUIRED (%s finding(s))' "$findings" || printf 'NO FINDINGS DETECTED')"
  printf '%s\n' "Note: This is a best-effort review, not a complete privilege or login-path audit."
  lam_audit "USER_REVIEW" "$username" "SUCCESS" || lam_warn "Could not write audit event."
  return 0
}
lam_create_user() {
  local username fullname shell home_choice
  local -a args
  ui_prompt "Username" username || { lam_info "User creation cancelled."; return 0; }
  lam_valid_name "$username" || { lam_warn "Invalid username format."; return; }
  ! lam_user_exists "$username" || { lam_warn "User already exists."; return; }
  ui_prompt "Full name (optional)" fullname || { lam_info "User creation cancelled."; return 0; }
  ui_prompt "Login shell [/bin/bash]" shell || { lam_info "User creation cancelled."; return 0; }
  shell="${shell:-/bin/bash}"
  [[ -x "$shell" ]] || { lam_warn "Shell is not executable or does not exist."; return; }
  ui_prompt "Create home directory? [Y/n]" home_choice || { lam_info "User creation cancelled."; return 0; }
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
  lam_select_user "Username to edit" || { lam_info "Edit cancelled."; return 0; }
  username="$SELECTED_USER"
  ui_menu "EDIT USER: $username" \
    "Change full name/comment" \
    "Change login shell" \
    "Change password" \
    "Lock password" \
    "Unlock password" \
    "Disable account (expire immediately)" \
    "Enable account (set expiry)" || return
  choice=$UI_RESULT
  case "$choice" in
    0)
      ui_prompt "New full name/comment" value || { lam_info "Edit cancelled."; return 0; }
      usermod -c "$value" "$username" && { lam_audit "USER_EDIT_COMMENT" "$username"; lam_success "Comment updated."; }
      ;;
    1)
      ui_prompt "New shell path" value || { lam_info "Edit cancelled."; return 0; }
      [[ -x "$value" ]] || { lam_warn "Invalid shell."; return; }
      usermod -s "$value" "$username" && { lam_audit "USER_EDIT_SHELL" "$username"; lam_success "Shell updated."; }
      ;;
    2) passwd "$username" && lam_audit "USER_PASSWORD_CHANGE" "$username" ;;
    3)
      if passwd -l "$username"; then
        lam_audit "USER_PASSWORD_LOCK" "$username" "SUCCESS"
        lam_success "Password locked. SSH public-key access may still be possible."
      else lam_audit "USER_PASSWORD_LOCK" "$username" "FAILED"; lam_error "Could not lock password."; fi
      ;;
    4)
      if passwd -u "$username"; then
        lam_audit "USER_PASSWORD_UNLOCK" "$username" "SUCCESS"
        lam_success "Password unlocked. Account expiry is unchanged."
      else lam_audit "USER_PASSWORD_UNLOCK" "$username" "FAILED"; lam_error "Could not unlock password."; fi
      ;;
    5)
      lam_confirm "Disable '$username' by expiring the account immediately? Password hash and shell are not modified." || return 0
      if usermod --expiredate 1 "$username"; then
        lam_audit "USER_ACCOUNT_DISABLE" "$username" "SUCCESS"
        lam_success "Account expiry set to the past. Verify effective SSH/PAM policy."
      else lam_audit "USER_ACCOUNT_DISABLE" "$username" "FAILED"; lam_error "Could not disable account."; fi
      ;;
    6)
      ui_prompt "Expiry date YYYY-MM-DD or 'never'" value || return 0
      if [[ "$value" == "never" ]]; then
        lam_confirm "Set account expiry to never?" || return 0
        if usermod --expiredate "" "$username"; then
          lam_audit "USER_ACCOUNT_ENABLE" "$username" "SUCCESS" "expiry=never"
          lam_success "Account expiry cleared. Password lock state was not changed."
        else lam_audit "USER_ACCOUNT_ENABLE" "$username" "FAILED"; lam_error "Could not update account expiry."; fi
      elif [[ "$value" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$value" >/dev/null 2>&1; then
        if usermod --expiredate "$value" "$username"; then
          lam_audit "USER_ACCOUNT_ENABLE" "$username" "SUCCESS" "expiry=$value"
          lam_success "Account expiry updated. Password lock state was not changed."
        else lam_audit "USER_ACCOUNT_ENABLE" "$username" "FAILED"; lam_error "Could not update account expiry."; fi
      else lam_warn "Invalid expiry date. Use YYYY-MM-DD or never."; return 1; fi
      ;;
  esac
}

lam_delete_user() {
  local username choice
  lam_select_user "Username to delete" || { lam_info "Delete cancelled."; return 0; }
  username="$SELECTED_USER"
  if lam_is_protected_account "$username"; then
    lam_error "Refusing to delete protected system account '$username'."
    lam_audit "USER_DELETE" "$username" "BLOCKED" "protected account"
    return 0
  fi
  local selected_record selected_uid selected_shell category
  selected_record=$(getent passwd "$username") || { lam_warn "User no longer exists."; return 0; }
  IFS=: read -r _ _ selected_uid _ _ _ selected_shell <<< "$selected_record"
  category=$(lam_account_category "$username" "$selected_uid" "$selected_shell")
  if [[ "$category" == SERVICE || "$category" == SYSTEM ]]; then
    lam_warn "This account is classified as $category. Deleting system/service accounts can break services."
    lam_confirm "Are you absolutely sure you want to continue?" || { lam_info "Cancelled."; return 0; }
  fi
  printf '\n'
  getent passwd "$username"
  id "$username"
  lam_confirm "Permanently delete user '$username'?" || { lam_info "Cancelled."; return; }
  ui_menu "HOME DIRECTORY" "Keep home directory" "Delete home directory and mail spool" || return 0
  choice=$UI_RESULT
  if (( choice == 1 )); then
    userdel -r "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  else
    userdel "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  fi
  lam_audit "USER_DELETE" "$username" "SUCCESS" "remove_home=$((choice == 1))"
  lam_success "User deleted. Files outside the home directory are not removed."
}
\n-----------------------------------------------'
  local index=0
  for username in "${candidates[@]}"; do
    gecos=$(getent passwd "$username" | cut -d: -f5 | cut -d, -f1)
    display+=$(printf '\n%-5s %-22s %s' "$((index+1))" "$username" "$gecos")
    ((index+=1))
  done
  ui_finder "AVAILABLE USERS" "$display" 2

  ui_prompt "$prompt (username/number; :q to cancel)" input || return 1
  [[ -n "$input" ]] || { lam_warn "Username cannot be empty."; return 1; }

  # Exact matches are accepted only when present in the displayed candidate list.
  for username in "${candidates[@]}"; do
    if [[ "$input" == "$username" ]]; then
      SELECTED_USER="$username"
      return 0
    fi
  done
  if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#candidates[@]} )); then
    SELECTED_USER="${candidates[$((input-1))]}"
    return 0
  fi

  lam_warn "User '$input' does not exist or is not in the displayed list."
  return 1
}


lam_is_protected_account() {
  local username="$1" uid
  uid=$(getent passwd "$username" | cut -d: -f3)
  [[ "$uid" == "0" || "$uid" == "65534" ]] && return 0
  case "$username" in
    root|nobody|daemon|bin|sys|sync|shutdown|halt|man|lp|mail|news|uucp|proxy|www-data|backup|list|irc|gnats|_apt)
      return 0 ;;
  esac
  return 1
}

lam_account_category() {
  local username="$1" uid="$2" shell="$3" min
  min=$(lam_uid_min)
  if lam_is_protected_account "$username"; then
    printf 'PROTECTED'
  elif (( uid < min )); then
    printf 'SYSTEM'
  elif [[ "$shell" == */nologin || "$shell" == */false ]]; then
    printf 'SERVICE'
  else
    printf 'REGULAR'
  fi
}

lam_list_accounts() {
  local mode="${1:-all}" username uid gid gecos home shell category primary
  printf '%-20s %-7s %-18s %-10s %-25s %s\n' USER UID PRIMARY_GROUP CATEGORY HOME SHELL
  printf '%s\n' '---------------------------------------------------------------------------------------------------------------'
  while IFS=: read -r username _ uid gid gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    category=$(lam_account_category "$username" "$uid" "$shell")
    case "$mode" in
      regular) [[ "$category" == REGULAR ]] || continue ;;
      system) [[ "$category" == SYSTEM || "$category" == SERVICE || "$category" == PROTECTED ]] || continue ;;
      all) ;;
      *) lam_warn "Unknown account-list mode: $mode"; return 1 ;;
    esac
    primary=$(getent group "$gid" | cut -d: -f1)
    printf '%-20s %-7s %-18s %-10s %-25s %s\n' "$username" "$uid" "${primary:-$gid}" "$category" "$home" "$shell"
  done < <(getent passwd)
}

lam_list_regular_users() { lam_list_accounts regular; }
lam_list_system_accounts() { lam_list_accounts system; }
lam_list_all_accounts() { lam_list_accounts all; }

lam_list_users() { lam_list_regular_users; }

lam_review_user() {
  local username record uid gid gecos home shell groups password_line password_state
  local chage_output sudo_output findings=0 group
  local -a group_array=()
  lam_select_user "Username to review" || { lam_info "Review cancelled."; return 0; }
  username="$SELECTED_USER"
  record=$(getent passwd "$username") || { lam_warn "User record is no longer available."; return 0; }
  IFS=: read -r _ _ uid gid gecos home shell <<< "$record"
  groups=$(id -nG "$username" 2>/dev/null || true)
  read -r -a group_array <<< "$groups"
  password_line=$(passwd -S "$username" 2>/dev/null || true)
  password_state=$(awk '{print $2}' <<< "$password_line")
  chage_output=$(chage -l "$username" 2>/dev/null || true)
  sudo_output=$(sudo -l -U "$username" 2>&1 || true)

  printf '\n%s\n' "USER SECURITY REVIEW"
  printf '%s\n' '================================================'
  printf '\n%s\n' "IDENTITY"
  printf '  Username       : %s\n' "$username"
  printf '  UID            : %s\n' "$uid"
  printf '  Primary Group  : %s (%s)\n' "$(getent group "$gid" | cut -d: -f1)" "$gid"
  printf '  Full Name      : %s\n' "${gecos%%,*}"
  printf '  Home Directory : %s\n' "$home"
  printf '  Login Shell    : %s\n' "$shell"

  local account_expiry expiry_state expiry_epoch today_epoch shell_state key_count sshd_pam sshd_pubkey sshd_password
  account_expiry=$(LC_ALL=C chage -l "$username" 2>/dev/null | sed -n 's/^Account expires[[:space:]]*:[[:space:]]*//p' | head -n1)
  expiry_state="UNKNOWN"
  if [[ "$account_expiry" =~ ^never$ ]]; then
    expiry_state="NEVER"
  elif [[ -n "$account_expiry" ]] && expiry_epoch=$(date -d "$account_expiry" +%s 2>/dev/null) && today_epoch=$(date -d today +%s); then
    if (( expiry_epoch < today_epoch )); then expiry_state="EXPIRED"; else expiry_state="ACTIVE"; fi
  fi
  if [[ "$shell" == */nologin || "$shell" == */false ]]; then shell_state="NON-INTERACTIVE"; else shell_state="INTERACTIVE"; fi

  printf '\n%s\n' "ACCOUNT STATUS"
  case "$expiry_state" in
    EXPIRED) printf '  Account        : DISABLED (account expired)\n' ;;
    ACTIVE|NEVER) printf '  Account        : ACTIVE\n' ;;
    *) printf '  Account        : UNKNOWN (could not determine expiry)\n' ;;
  esac
  case "$password_state" in
    L) printf '  Password       : LOCKED (password authentication disabled)\n' ;;
    NP) printf '  Password       : NO PASSWORD SET\n' ;;
    P) printf '  Password       : SET\n' ;;
    *) printf '  Password       : UNKNOWN (%s)\n' "${password_state:-unavailable}" ;;
  esac
  printf '  Account Expiry : %s\n' "${account_expiry:-unknown}"
  printf '  Login Shell    : %s\n' "$shell_state"
  if [[ -n "$chage_output" ]]; then while IFS= read -r line; do printf '  %s\n' "$line"; done <<< "$chage_output"; fi

  printf '\n%s\n' "SSH ACCESS INDICATORS"
  if [[ "$expiry_state" == EXPIRED || "$shell_state" == NON-INTERACTIVE ]]; then
    printf '  Account Gate   : EXPIRED or non-interactive shell; SSH login is blocked/restricted by account policy\n'
  elif [[ "$expiry_state" == ACTIVE || "$expiry_state" == NEVER ]]; then
    printf '  Account Gate   : NOT EXPIRED; effective SSH access still depends on sshd/PAM policy\n'
  else printf '  Account Gate   : UNKNOWN\n'; fi
  key_count=0
  if [[ -n "$home" && -d "$home/.ssh" ]]; then key_count=$(find "$home/.ssh" -maxdepth 1 -type f -name 'authorized_keys*' -readable -exec cat {} + 2>/dev/null | awk 'NF && $1 !~ /^#/ {n++} END {print n+0}'); fi
  printf '  Authorized Keys: %s readable key(s) detected\n' "$key_count"
  if lam_have sshd; then
    sshd_pam=$(sshd -T 2>/dev/null | awk '$1=="usepam"{print $2;exit}')
    sshd_pubkey=$(sshd -T 2>/dev/null | awk '$1=="pubkeyauthentication"{print $2;exit}')
    sshd_password=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2;exit}')
    printf '  sshd UsePAM    : %s\n' "${sshd_pam:-unknown}"
    printf '  Pubkey Auth    : %s\n' "${sshd_pubkey:-unknown}"
    printf '  Password Auth  : %s\n' "${sshd_password:-unknown}"
  else printf '  sshd Config    : unavailable\n'; fi
  printf '\n%s\n' "GROUP MEMBERSHIP"
  printf '  [PRIMARY] %s\n' "$(getent group "$gid" | cut -d: -f1)"
  for group in "${group_array[@]}"; do
    [[ "$group" == "$(getent group "$gid" | cut -d: -f1)" ]] && continue
    printf '  [MEMBER]  %s\n' "$group"
  done

  printf '\n%s\n' "SUDO PRIVILEGES (BEST EFFORT)"
  if lam_have sudo; then
    printf '%s\n' "$sudo_output" | sed 's/^/  /'
  else
    printf '  sudo is not installed.\n'
  fi

  printf '\n%s\n' "SECURITY FINDINGS"
  for group in $groups; do
    case "$group" in
      sudo|wheel|lam-super-admins)
        printf '  [WARN] Privileged group membership: %s\n' "$group"
        ((findings+=1))
        ;;
      adm|systemd-journal)
        printf '  [WARN] Read access to system logs may be available via group: %s\n' "$group"
        ((findings+=1))
        ;;
      docker|lxd|libvirt)
        printf '  [HIGH] Group %s may provide powerful daemon/host-level access.\n' "$group"
        ((findings+=1))
        ;;
    esac
  done
  if [[ "$password_state" == L ]]; then
    printf '  [INFO] Password hash is locked; this alone does not guarantee SSH-key access is blocked.\n'
  elif [[ "$password_state" == NP ]]; then
    printf '  [WARN] No password is set.\n'
    ((findings+=1))
  fi
  if grep -qiE 'NOPASSWD:|may run the following commands' <<< "$sudo_output"; then
    if grep -q 'NOPASSWD:' <<< "$sudo_output"; then
      printf '  [WARN] Sudo policy includes NOPASSWD command access; inspect every allowed command/script.\n'
    else
      printf '  [INFO] Sudo privileges are present; review the command list above.\n'
    fi
    ((findings+=1))
  fi
  if [[ -n "$home" && -d "$home/.ssh" ]]; then
    local key_count
    key_count=$(find "$home/.ssh" -maxdepth 1 -type f -name 'authorized_keys*' -readable -exec cat {} + 2>/dev/null | awk 'NF && $1 !~ /^#/ {n++} END {print n+0}')
    printf '  [INFO] Readable authorized SSH public keys detected: %s\n' "$key_count"
  fi
  if (( findings == 0 )); then
    printf '  [OK] No findings from the limited checks performed.\n'
  fi
  printf '\n%s\n' "================================================"
  printf '  Assessment: %s\n' "$([[ $findings -gt 0 ]] && printf 'REVIEW REQUIRED (%s finding(s))' "$findings" || printf 'NO FINDINGS DETECTED')"
  printf '%s\n' "Note: This is a best-effort review, not a complete privilege or login-path audit."
  lam_audit "USER_REVIEW" "$username" "SUCCESS" || lam_warn "Could not write audit event."
  return 0
}
lam_create_user() {
  local username fullname shell home_choice
  local -a args
  ui_prompt "Username" username || { lam_info "User creation cancelled."; return 0; }
  lam_valid_name "$username" || { lam_warn "Invalid username format."; return; }
  ! lam_user_exists "$username" || { lam_warn "User already exists."; return; }
  ui_prompt "Full name (optional)" fullname || { lam_info "User creation cancelled."; return 0; }
  ui_prompt "Login shell [/bin/bash]" shell || { lam_info "User creation cancelled."; return 0; }
  shell="${shell:-/bin/bash}"
  [[ -x "$shell" ]] || { lam_warn "Shell is not executable or does not exist."; return; }
  ui_prompt "Create home directory? [Y/n]" home_choice || { lam_info "User creation cancelled."; return 0; }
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
  lam_select_user "Username to edit" || { lam_info "Edit cancelled."; return 0; }
  username="$SELECTED_USER"
  ui_menu "EDIT USER: $username" \
    "Change full name/comment" \
    "Change login shell" \
    "Change password" \
    "Lock password" \
    "Unlock password" \
    "Disable account (expire immediately)" \
    "Enable account (set expiry)" || return
  choice=$UI_RESULT
  case "$choice" in
    0)
      ui_prompt "New full name/comment" value || { lam_info "Edit cancelled."; return 0; }
      usermod -c "$value" "$username" && { lam_audit "USER_EDIT_COMMENT" "$username"; lam_success "Comment updated."; }
      ;;
    1)
      ui_prompt "New shell path" value || { lam_info "Edit cancelled."; return 0; }
      [[ -x "$value" ]] || { lam_warn "Invalid shell."; return; }
      usermod -s "$value" "$username" && { lam_audit "USER_EDIT_SHELL" "$username"; lam_success "Shell updated."; }
      ;;
    2) passwd "$username" && lam_audit "USER_PASSWORD_CHANGE" "$username" ;;
    3)
      if passwd -l "$username"; then
        lam_audit "USER_PASSWORD_LOCK" "$username" "SUCCESS"
        lam_success "Password locked. SSH public-key access may still be possible."
      else lam_audit "USER_PASSWORD_LOCK" "$username" "FAILED"; lam_error "Could not lock password."; fi
      ;;
    4)
      if passwd -u "$username"; then
        lam_audit "USER_PASSWORD_UNLOCK" "$username" "SUCCESS"
        lam_success "Password unlocked. Account expiry is unchanged."
      else lam_audit "USER_PASSWORD_UNLOCK" "$username" "FAILED"; lam_error "Could not unlock password."; fi
      ;;
    5)
      lam_confirm "Disable '$username' by expiring the account immediately? Password hash and shell are not modified." || return 0
      if usermod --expiredate 1 "$username"; then
        lam_audit "USER_ACCOUNT_DISABLE" "$username" "SUCCESS"
        lam_success "Account expiry set to the past. Verify effective SSH/PAM policy."
      else lam_audit "USER_ACCOUNT_DISABLE" "$username" "FAILED"; lam_error "Could not disable account."; fi
      ;;
    6)
      ui_prompt "Expiry date YYYY-MM-DD or 'never'" value || return 0
      if [[ "$value" == "never" ]]; then
        lam_confirm "Set account expiry to never?" || return 0
        if usermod --expiredate "" "$username"; then
          lam_audit "USER_ACCOUNT_ENABLE" "$username" "SUCCESS" "expiry=never"
          lam_success "Account expiry cleared. Password lock state was not changed."
        else lam_audit "USER_ACCOUNT_ENABLE" "$username" "FAILED"; lam_error "Could not update account expiry."; fi
      elif [[ "$value" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$value" >/dev/null 2>&1; then
        if usermod --expiredate "$value" "$username"; then
          lam_audit "USER_ACCOUNT_ENABLE" "$username" "SUCCESS" "expiry=$value"
          lam_success "Account expiry updated. Password lock state was not changed."
        else lam_audit "USER_ACCOUNT_ENABLE" "$username" "FAILED"; lam_error "Could not update account expiry."; fi
      else lam_warn "Invalid expiry date. Use YYYY-MM-DD or never."; return 1; fi
      ;;
  esac
}

lam_delete_user() {
  local username choice
  lam_select_user "Username to delete" || { lam_info "Delete cancelled."; return 0; }
  username="$SELECTED_USER"
  if lam_is_protected_account "$username"; then
    lam_error "Refusing to delete protected system account '$username'."
    lam_audit "USER_DELETE" "$username" "BLOCKED" "protected account"
    return 0
  fi
  local selected_record selected_uid selected_shell category
  selected_record=$(getent passwd "$username") || { lam_warn "User no longer exists."; return 0; }
  IFS=: read -r _ _ selected_uid _ _ _ selected_shell <<< "$selected_record"
  category=$(lam_account_category "$username" "$selected_uid" "$selected_shell")
  if [[ "$category" == SERVICE || "$category" == SYSTEM ]]; then
    lam_warn "This account is classified as $category. Deleting system/service accounts can break services."
    lam_confirm "Are you absolutely sure you want to continue?" || { lam_info "Cancelled."; return 0; }
  fi
  printf '\n'
  getent passwd "$username"
  id "$username"
  lam_confirm "Permanently delete user '$username'?" || { lam_info "Cancelled."; return; }
  ui_menu "HOME DIRECTORY" "Keep home directory" "Delete home directory and mail spool" || return 0
  choice=$UI_RESULT
  if (( choice == 1 )); then
    userdel -r "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  else
    userdel "$username" || { lam_audit "USER_DELETE" "$username" "FAILED"; return 1; }
  fi
  lam_audit "USER_DELETE" "$username" "SUCCESS" "remove_home=$((choice == 1))"
  lam_success "User deleted. Files outside the home directory are not removed."
}
