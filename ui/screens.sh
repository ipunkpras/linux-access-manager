#!/usr/bin/env bash

ui_dashboard() {
  local users groups admins operators
  users=$(lam_count_human_users)
  groups=$(lam_count_groups)
  admins=$(lam_count_group_members "$LAM_ADMIN_GROUP")
  operators=$(lam_count_group_members "$LAM_OPERATOR_GROUP")

  printf '\n  %sOVERVIEW%s\n\n' "$UI_BOLD" "$UI_RESET"
  ui_card "TOTAL USERS" "$users"
  ui_card "TOTAL GROUPS" "$groups"
  ui_card "SUPER ADMINS" "$admins"
  ui_card "OPERATORS" "$operators"
  printf '\n  %sMANAGEMENT%s\n' "$UI_BOLD" "$UI_RESET"
  printf '    User lifecycle     %sCreate · Review · Edit · Delete%s\n' "$UI_MUTED" "$UI_RESET"
  printf '    Group management   %sCreate · Membership%s\n' "$UI_MUTED" "$UI_RESET"
  printf '    Access control     %s5 default roles%s\n' "$UI_MUTED" "$UI_RESET"
  printf '    Audit              %sJSONL event history%s\n' "$UI_MUTED" "$UI_RESET"
}

ui_user_screen() {
  local data
  while true; do
    ui_menu "USER MANAGEMENT" \
      "List regular users" "List system/service accounts" "List all accounts" "Review user details" "Create user" "Edit user" "Delete user" || return 0
    case "$UI_RESULT" in
      -1) return 0 ;;
      0) data=$(lam_list_regular_users); ui_finder "REGULAR USERS" "$data" 2 ;;
      1) data=$(lam_list_system_accounts); ui_finder "SYSTEM / SERVICE ACCOUNTS" "$data" 2 ;;
      2) data=$(lam_list_all_accounts); ui_finder "ALL ACCOUNTS" "$data" 2 ;;
      3) ui_clear; ui_header; lam_review_user || lam_warn "User review completed with a warning."; ui_pause ;;
      4) ui_clear; ui_header; lam_create_user; ui_pause ;;
      5) ui_clear; ui_header; lam_edit_user; ui_pause ;;
      6) ui_clear; ui_header; lam_delete_user; ui_pause ;;
    esac
  done
}

ui_group_screen() {
  local data
  while true; do
    ui_menu "GROUP MANAGEMENT" \
      "List groups" "Create group" "Add existing user to group" "Remove user from group" || return 0
    case "$UI_RESULT" in
      -1) return 0 ;;
      0) data=$(lam_list_groups); ui_finder "GROUPS" "$data" 2 ;;
      1) ui_clear; ui_header; lam_create_group; ui_pause ;;
      2) ui_clear; ui_header; lam_add_user_to_group; ui_pause ;;
      3) ui_clear; ui_header; lam_remove_user_from_group; ui_pause ;;
    esac
  done
}

ui_access_screen() {
  local data
  while true; do
    ui_menu "ACCESS CONTROL" \
      "Assign role to user" "View role groups and sudoers policy" "Discover and attach system/user services" "List attached services" "Detach a managed service" "Regenerate/validate sudoers policy" "Initialize/repair managed RBAC" || return 0
    case "$UI_RESULT" in
      -1) return 0 ;;
      0) ui_clear; ui_header; lam_role_menu; ui_pause ;;
      1) data=$(lam_role_status); ui_finder "ROLE GROUPS & SUDOERS POLICY" "$data" 0 ;;
      2) ui_clear; ui_header; lam_service_attach; ui_pause ;;
      3) data=$(lam_service_list); ui_finder "ATTACHED SERVICES" "$data" 1 ;;
      4) ui_clear; ui_header; lam_service_detach; ui_pause ;;
      5) ui_clear; ui_header; lam_generate_sudoers && lam_success "Policy validated and refreshed."; ui_pause ;;
      6) ui_clear; ui_header; lam_ensure_role_groups && lam_generate_sudoers && lam_success "Managed role groups and sudoers policy initialized/validated."; ui_pause ;;
    esac
  done
}

lam_main() {
  local data
  lam_require_root
  lam_require_commands
  lam_detect_system
  # inspection-only startup: no role migration, group creation, or sudoers rewrite.

  while true; do
    ui_clear
    ui_header
    ui_dashboard
    printf '\n'
    ui_menu "MAIN MENU" \
      "User Management" \
      "Group Management" \
      "Role & Permission" \
      "Audit Logs" \
      "System Information" || exit 0
    case "$UI_RESULT" in
      -1) exit 0 ;;
      0) ui_user_screen ;;
      1) ui_group_screen ;;
      2) ui_access_screen ;;
      3) data=$(lam_audit_view); ui_finder "AUDIT LOGS (LATEST 40 EVENTS)" "$data" 0 ;;
      4) data=$(lam_system_info); ui_finder "SYSTEM INFORMATION" "$data" 0 ;;
    esac
  done
}
