#!/usr/bin/env bash

lam_select_user() {
  local prompt="${1:-Username}" input username min uid gecos home shell
  local -a candidates=()

  min=$(lam_uid_min)
  while IFS=: read -r username _ uid _ gecos home shell; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    (( uid >= min )) || continue
    [[ "$shell" != */nologin && "$shell" != */false ]] || continue
    candidates+=("$username")
  done < <(getent passwd)

  printf '\n%s\n' "Available users:"
  if (("${#candidates[@]}" == 0)); then
    lam_warn "No regular user accounts found (UID_MIN=$min)."
    return 1
  fi

  printf '%-5s %-22s %s\n' "NO." "USERNAME" "FULL NAME"
  printf '%s\n' '-----------------------------------------------'
  local index=0
  for username in "${candidates[@]}"; do
    gecos=$(getent passwd "$username" | cut -d: -f5 | cut -d, -f1)
    printf '%-5s %-22s %s\n' "$((index+1))" "$username" "$gecos"
    ((index+=1))
  done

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
  local mode="${1:-all}" username uid gid gecos home shell min category primary
  min=$(lam_uid_min)
  printf '%-20s %-7s %-18s %-10s %-25s %s\\n' USER UID PRIMARY_GROUP CATEGORY HOME SHELL
  printf '%s\\n' '---------------------------------------------------------------------------------------------------------------'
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
    printf '%-20s %-7s %-18s %-10s %-25s %s\\n' "$username" "$uid" "${primary:-$gid}" "$category" "$home" "$shell"
  done < <(getent passwd)
}

lam_list_regular_users() { lam_list_accounts regular; }
lam_list_system_accounts() { lam_list_accounts system; }
lam_list_all_accounts() { lam_list_accounts all; }

lam_list_users() { lam_list_regular_users; }

