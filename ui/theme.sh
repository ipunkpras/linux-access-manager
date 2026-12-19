#!/usr/bin/env bash

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  UI_RESET=$'\033[0m'
  UI_BOLD=$'\033[1m'
  UI_DIM=$'\033[2m'
  UI_CYAN=$'\033[38;2;86;212;255m'
  UI_BLUE=$'\033[38;2;112;146;255m'
  UI_GREEN=$'\033[38;2;91;220;160m'
  UI_YELLOW=$'\033[38;2;255;199;95m'
  UI_RED=$'\033[38;2;255;110;125m'
  UI_VIOLET=$'\033[38;2;185;145;255m'
  UI_WHITE=$'\033[97m'
  UI_MUTED=$'\033[38;2;145;155;175m'
else
  UI_RESET=''; UI_BOLD=''; UI_DIM=''; UI_CYAN=''; UI_BLUE=''
  UI_GREEN=''; UI_YELLOW=''; UI_RED=''; UI_VIOLET=''; UI_WHITE=''; UI_MUTED=''
fi

ui_clear() {
  if [[ -t 1 ]]; then printf '\033[2J\033[H'; else printf '\n'; fi
}

ui_rule() {
  printf '%s%s%s\n' "$UI_MUTED" "────────────────────────────────────────────────────────────────────────" "$UI_RESET"
}

ui_header() {
  lam_detect_system
  printf '%s╭──────────────────────────────────────────────────────────────────────╮%s\n' "$UI_CYAN" "$UI_RESET"
  printf '%s│%s  %s◆ LAM%s  %sLINUX ACCESS MANAGER%s                         %sv%s%s\n' \
    "$UI_CYAN" "$UI_RESET" "$UI_VIOLET" "$UI_RESET" "$UI_BOLD" "$UI_RESET" "$UI_MUTED" "$LAM_VERSION" "$UI_RESET"
  if [[ "${LAM_READONLY:-0}" == 1 ]]; then
    printf '%s│%s  %sREAD-ONLY MODE · Inspection only · Mutations disabled%s\n' "$UI_CYAN" "$UI_RESET" "$UI_YELLOW" "$UI_RESET"
  else
    printf '%s│%s  %sIdentity · Users · Groups · Privileges%s\n' "$UI_CYAN" "$UI_RESET" "$UI_MUTED" "$UI_RESET"
  fi
  printf '%s├──────────────────────────────────────────────────────────────────────┤%s\n' "$UI_CYAN" "$UI_RESET"
  printf '%s│%s  %-28.28s  %-34.34s%s\n' "$UI_CYAN" "$UI_RESET" "HOST  $HOST_NAME" "OS  $OS_NAME" "$UI_CYAN"
  printf '%s╰──────────────────────────────────────────────────────────────────────╯%s\n' "$UI_CYAN" "$UI_RESET"
}

ui_card() {
  local label="$1" value="$2"
  printf '  %s┌──────────────────────┐%s\n' "$UI_MUTED" "$UI_RESET"
  printf '  %s│%s %-20s %s│%s\n' "$UI_MUTED" "$UI_RESET" "$label" "$UI_MUTED" "$UI_RESET"
  printf '  %s│%s %s%-20s%s %s│%s\n' "$UI_MUTED" "$UI_RESET" "$UI_BOLD" "$value" "$UI_RESET" "$UI_MUTED" "$UI_RESET"
  printf '  %s└──────────────────────┘%s\n' "$UI_MUTED" "$UI_RESET"
}
