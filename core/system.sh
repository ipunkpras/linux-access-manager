#!/usr/bin/env bash

lam_detect_system() {
  OS_NAME="Linux"
  OS_ID="unknown"
  OS_VERSION="unknown"
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_NAME="${PRETTY_NAME:-Linux}"
    OS_ID="${ID:-unknown}"
    OS_VERSION="${VERSION_ID:-unknown}"
  fi
  HOST_NAME=$(hostname -f 2>/dev/null || hostname 2>/dev/null || printf unknown)
  KERNEL_VERSION=$(uname -r 2>/dev/null || printf unknown)
  ARCHITECTURE=$(uname -m 2>/dev/null || printf unknown)
}

lam_system_info() {
  lam_detect_system
  printf '%s\n' "Hostname        : $HOST_NAME"
  printf '%s\n' "Distribution    : $OS_NAME"
  printf '%s\n' "OS ID/version   : $OS_ID / $OS_VERSION"
  printf '%s\n' "Kernel          : $KERNEL_VERSION"
  printf '%s\n' "Architecture    : $ARCHITECTURE"
  printf '%s\n' "Bash            : $BASH_VERSION"
  printf '%s\n' "sudo            : $(lam_have sudo && echo available || echo unavailable)"
  printf '%s\n' "visudo          : $(lam_have visudo && echo available || echo unavailable)"
  printf '%s\n' "setfacl         : $(lam_have setfacl && echo available || echo unavailable)"
}

lam_count_human_users() {
  local min
  min=$(lam_uid_min)
  getent passwd | awk -F: -v min="$min" '$3 ~ /^[0-9]+$/ && $3 >= min {n++} END {print n+0}'
}

lam_count_groups() {
  getent group | awk 'END {print NR+0}'
}

lam_count_group_members() {
  local group entry
  group="$1"
  # A missing role group is normal before RBAC initialization on a fresh host.
  # Do not let getent's non-zero status break the dashboard under pipefail.
  entry=$(getent group "$group" 2>/dev/null) || {
    printf '0'
    return 0
  }
  awk -F: '{n=split($4,a,","); if ($4=="") n=0; print n+0}' <<< "$entry"
}
