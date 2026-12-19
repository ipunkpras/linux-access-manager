#!/usr/bin/env bash

ui_dashboard() {
  local users groups admins operators roles admin_group operator_group
  users=$(lam_count_human_users 2>/dev/null) || users=0
  groups=$(lam_count_groups 2>/dev/null) || groups=0
  admin_group=$(lam_role_group super-admin || printf '%s' "$LAM_ADMIN_GROUP")
  operator_group=$(lam_role_group operator || printf '%s' "$LAM_OPERATOR_GROUP")
  admins=$(lam_count_group_members "$admin_group" 2>/dev/null) || admins=0
  operators=$(lam_count_group_members "$operator_group" 2>/dev/null) || operators=0
  roles=$(lam_rbac_roles 2>/dev/null | awk -F '\t' 'END {print NR+0}') || roles=0

  printf '\n  %sOVERVIEW%s\n\n' "$UI_BOLD" "$UI_RESET"
  ui_card "TOTAL USERS" "$users"
  ui_card "TOTAL GROUPS" "$groups"
  ui_card "SUPER ADMINS" "$admins"
  ui_card "OPERATORS" "$operators"
  if [[ "${LAM_READONLY:-0}" == 1 ]]; then
    printf '\n  %sSECURITY MODE: READ-ONLY\n' "$UI_YELLOW"
  fi
  printf '\n  %sMANAGEMENT%s\n' "$UI_BOLD" "$UI_RESET"
  printf '    User lifecycle     %sCreate · Review · Edit · Delete%s\n' "$UI_MUTED" "$UI_RESET"
  printf '    Group management   %sCreate · Membership%s\n' "$UI_MUTED" "$UI_RESET"
  printf '    Access control     %s%s configured roles%s\n' "$UI_MUTED" "$roles" "$UI_RESET"
  printf '    Audit              %sJSONL event history%s\n' "$UI_MUTED" "$UI_RESET"
}

ui_user_screen() {
  local data
  while true; do
    if [[ "${LAM_READONLY:-0}" == 1 ]]; then
      ui_menu "USER MANAGEMENT · READ-ONLY" \
        "List regular users" "List system/service accounts" "List all accounts" "Review user details" || return 0
    else
      ui_menu "USER MANAGEMENT" \
        "List regular users" "List system/service accounts" "List all accounts" "Review user details" "Create user" "Edit user" "Delete user" || return 0
    fi
    case "$UI_RESULT" in
      -1) return 0 ;;
      0) data=$(lam_list_regular_users); ui_finder "REGULAR USERS" "$data" 2 ;;
      1) data=$(lam_list_system_accounts); ui_finder "SYSTEM / SERVICE ACCOUNTS" "$data" 2 ;;
      2) data=$(lam_list_all_accounts); ui_finder "ALL ACCOUNTS" "$data" 2 ;;
      3) ui_clear; ui_header; lam_review_user || lam_warn "User review completed with a warning."; ui_pause ;;
      4) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_create_user; ui_pause; } ;;
      5) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_edit_user; ui_pause; } ;;
      6) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_delete_user; ui_pause; } ;;
    esac
  done
}

ui_group_screen() {
  local data
  while true; do
    if [[ "${LAM_READONLY:-0}" == 1 ]]; then
      ui_menu "GROUP MANAGEMENT · READ-ONLY" "List groups" || return 0
    else
      ui_menu "GROUP MANAGEMENT" \
        "List groups" "Create group" "Add existing user to group" "Remove user from group" || return 0
    fi
    case "$UI_RESULT" in
      -1) return 0 ;;
      0) data=$(lam_list_groups); ui_finder "GROUPS" "$data" 2 ;;
      1) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_create_group; ui_pause; } ;;
      2) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_add_user_to_group; ui_pause; } ;;
      3) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_remove_user_from_group; ui_pause; } ;;
    esac
  done
}

ui_access_screen() {
  local data
  while true; do
    if [[ "${LAM_READONLY:-0}" == 1 ]]; then
      ui_menu "ACCESS CONTROL · READ-ONLY" \
        "View role groups and sudoers policy" \
        "List attached services" \
        "RBAC Health Check" || return 0
    else
      ui_menu "ACCESS CONTROL" \
        "Assign role to user" \
        "View role groups and sudoers policy" \
        "Discover and attach system/user services" \
        "List attached services" \
        "Detach a managed service" \
        "RBAC Initialization" \
        "Adopt existing role groups (upgrade)" \
        "RBAC Health Check" \
        "RBAC Configuration Repair" \
        "Regenerate/validate sudoers policy" || return 0
    fi
    case "$UI_RESULT" in
      -1) return 0 ;;
      0)
        if [[ "${LAM_READONLY:-0}" == 1 ]]; then
          data=$(lam_role_status); ui_finder "ROLE GROUPS & SUDOERS POLICY" "$data" 0
        else
          ui_clear; ui_header; lam_role_menu; ui_pause
        fi
        ;;
      1)
        if [[ "${LAM_READONLY:-0}" == 1 ]]; then
          data=$(lam_service_list); ui_finder "ATTACHED SERVICES" "$data" 1
        else
          data=$(lam_role_status); ui_finder "ROLE GROUPS & SUDOERS POLICY" "$data" 0
        fi
        ;;
      2)
        if [[ "${LAM_READONLY:-0}" == 1 ]]; then
          data=$(lam_rbac_health_check || true); printf '%s\n' "$data"; ui_pause
        else
          ui_clear; ui_header; lam_service_attach; ui_pause
        fi
        ;;
      3) [[ "${LAM_READONLY:-0}" == 1 ]] || { data=$(lam_service_list); ui_finder "ATTACHED SERVICES" "$data" 1; } ;;
      4) [[ "${LAM_READONLY:-0}" == 1 ]] || { ui_clear; ui_header; lam_service_detach; ui_pause; } ;;
      5)
        ui_clear; ui_header
        printf '%s\n' "RBAC INITIALIZATION REVIEW"
        printf '%s\n' "----------------------------------------------"
        lam_rbac_initialization_plan || lam_warn "Could not build the initialization plan; check the role registry."
        printf '\nThis action creates only missing, unowned role groups and records their ownership. It does not migrate legacy groups or assign users.\n'
        if lam_confirm "Initialize managed RBAC?"; then lam_rbac_initialize || lam_warn "RBAC initialization reported an error."; else lam_info "Initialization cancelled."; fi
        ui_pause
        ;;
      6)
        ui_clear; ui_header
        printf '%s\n' "RBAC EXISTING-GROUP ADOPTION REVIEW"
        printf '%s\n' "Existing groups with these exact LAM role names will become managed by LAM; missing role groups will be created."
        lam_rbac_initialization_plan || lam_warn "Could not build the adoption plan; check the role registry."
        lam_warn "Super Admin group members receive unrestricted sudo when the policy is installed. Future LAM role assignments can remove a user's membership from any managed role group."
        if lam_confirm "Adopt existing role groups and create missing groups?"; then lam_rbac_adopt_existing_groups || lam_warn "RBAC adoption reported an error."; else lam_info "Adoption cancelled."; fi
        ui_pause
        ;;
      7) data=$(lam_rbac_health_check || true); printf '%s\n' "$data"; ui_pause ;;
      8)
        ui_clear; ui_header
        printf '%s\n' "RBAC CONFIGURATION REPAIR"
        printf '%s\n' "This repairs only groups recorded in the ownership manifest and rebuilds the managed sudoers policy."
        if lam_confirm "Repair managed RBAC configuration?"; then lam_rbac_repair || lam_warn "RBAC repair reported an error."; else lam_info "Repair cancelled."; fi
        ui_pause
        ;;
      9) ui_clear; ui_header; lam_rbac_validate_manifest && lam_generate_sudoers && lam_success "Policy validated and refreshed."; ui_pause ;;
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
