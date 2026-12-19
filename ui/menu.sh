#!/usr/bin/env bash

# Keyboard menu: arrows or j/k, Enter to select, q/Esc to go back.
# If stdin/stdout are not a TTY, fall back to numbered prompts.
ui_menu() {
  local title="$1"; shift
  local -a options=("$@")
  local selected=0 key seq i
  UI_RESULT=-1

  if [[ ! -t 0 || ! -t 1 ]]; then
    printf '\n%s\n' "$title"
    for i in "${!options[@]}"; do printf '  %d) %s\n' "$((i+1))" "${options[$i]}"; done
    printf '  0) Back\n'
    read -r -p "Select: " key || return 1
    [[ "$key" =~ ^[0-9]+$ ]] || return 1
    (( key == 0 )) && return 1
    (( key >= 1 && key <= ${#options[@]} )) || return 1
    UI_RESULT=$((key-1))
    return 0
  fi

  while true; do
    ui_clear
    ui_header
    printf '\n  %s%s%s\n\n' "$UI_BOLD" "$title" "$UI_RESET"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %s› %s%s%s\n' "$UI_CYAN" "$UI_BOLD" "${options[$i]}" "$UI_RESET"
      else
        printf '    %s\n' "${options[$i]}"
      fi
    done
    printf '\n'
    ui_rule
    printf '  %s↑/↓ Navigate   Enter Select   q/Esc Back%s\n' "$UI_MUTED" "$UI_RESET"

    key=''
    IFS= read -rsn1 key || return 1
    case "$key" in
      $'\x1b')
        seq=''
        IFS= read -rsn2 -t 0.15 seq || true
        case "$seq" in
          '[A') (( selected > 0 )) && ((selected-=1)) ;;
          '[B') (( selected < ${#options[@]}-1 )) && ((selected+=1)) ;;
          *) return 1 ;;
        esac
        ;;
      k|K) (( selected > 0 )) && ((selected-=1)) ;;
      j|J) (( selected < ${#options[@]}-1 )) && ((selected+=1)) ;;
      '') UI_RESULT=$selected; return 0 ;;
      q|Q) return 1 ;;
    esac
  done
}

ui_prompt() {
  local prompt="$1" destination="$2" value
  printf '%s◇%s %s\n' "$UI_VIOLET" "$UI_RESET" "$prompt"
  read -r -p "│ " value || return 1
  printf -v "$destination" '%s' "$value"
}

ui_password_prompt() {
  local prompt="$1" destination="$2" value
  printf '%s◇%s %s\n' "$UI_VIOLET" "$UI_RESET" "$prompt"
  read -r -s -p "│ " value || return 1
  printf '\n'
  printf -v "$destination" '%s' "$value"
}

ui_confirm() {
  local prompt="$1" answer
  read -r -p "$prompt [y/N]: " answer || return 1
  [[ "$answer" =~ ^[Yy]$ ]]
}

ui_pause() {
  printf '\n'
  read -r -p "Press Enter to continue..." _ || true
}
