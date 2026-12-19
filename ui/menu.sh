#!/usr/bin/env bash

# Native keyboard menu. Arrows or j/k navigate; Enter selects; q/Esc returns.
ui_menu() {
  local title="$1"; shift
  local -a options=("$@")
  local selected=0 key seq i row old_selected
  UI_RESULT=-1
  (("${#options[@]}" > 0)) || return 1

  if [[ ! -t 0 || ! -t 1 ]]; then
    printf '\n%s\n' "$title"
    for i in "${!options[@]}"; do printf '  %d) %s\n' "$((i+1))" "${options[$i]}"; done
    printf '  0) Back\n'
    read -r -p "Select: " key || { UI_RESULT=-1; return 0; }
    [[ "$key" =~ ^[0-9]+$ ]] || return 1
    if (( key == 0 )); then UI_RESULT=-1; return 0; fi
    (( key >= 1 && key <= ${#options[@]} )) || return 1
    UI_RESULT=$((key-1))
    return 0
  fi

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
  printf '  %s%s↑/↓ Navigate   Enter Select   q/Esc Back%s\n' "$UI_DIM" "$UI_MUTED" "$UI_RESET"
  printf '\033[?25l'

  while true; do
    key=''
    IFS= read -rsn1 key || { printf '\033[?25h'; return 1; }
    old_selected=$selected
    case "$key" in
      $'\x1b')
        seq=''
        IFS= read -rsn1 -t 0.15 seq || true
        if [[ "$seq" == "[" ]]; then
          key=''
          IFS= read -rsn1 -t 0.15 key || true
          case "$key" in
            A) (( selected > 0 )) && selected=$((selected-1)) ;;
            B) (( selected < ${#options[@]}-1 )) && selected=$((selected+1)) ;;
            *) ;;
          esac
        else
          UI_RESULT=-1
          printf '\033[?25h'
          return 0
        fi
        ;;
      k|K) (( selected > 0 )) && selected=$((selected-1)) ;;
      j|J) (( selected < ${#options[@]}-1 )) && selected=$((selected+1)) ;;
      '') UI_RESULT=$selected; printf '\033[?25h'; return 0 ;;
      q|Q) UI_RESULT=-1; printf '\033[?25h'; return 0 ;;
    esac

    if (( selected != old_selected )); then
      for i in "$old_selected" "$selected"; do
        row=$((10+i))
        printf '\033[%s;1H\033[2K' "$row"
        if (( i == selected )); then
          printf '  %s› %s%s%s' "$UI_CYAN" "$UI_BOLD" "${options[$i]}" "$UI_RESET"
        else
          printf '    %s' "${options[$i]}"
        fi
      done
    fi
  done
}

ui_prompt() {
  local prompt="$1" destination="$2" value
  printf '%s◇%s %s\n' "$UI_VIOLET" "$UI_RESET" "$prompt"
  printf '%s%s\n' "$UI_DIM$UI_MUTED" "  (type :q to go back / cancel)" "$UI_RESET"
  read -r -p "│ " value || { UI_CANCELLED=1; return 1; }
  case "$value" in
    :q|:Q|:back|:BACK|:cancel|:CANCEL) UI_CANCELLED=1; return 1 ;;
  esac
  UI_CANCELLED=0
  printf -v "$destination" '%s' "$value"
}

ui_password_prompt() {
  local prompt="$1" destination="$2" value
  printf '%s◇%s %s\n' "$UI_VIOLET" "$UI_RESET" "$prompt"
  printf '%s%s\n' "$UI_DIM$UI_MUTED" "  (type :q to go back / cancel)" "$UI_RESET"
  read -r -s -p "│ " value || { UI_CANCELLED=1; return 1; }
  printf '\n'
  case "$value" in
    :q|:Q|:back|:BACK|:cancel|:CANCEL) UI_CANCELLED=1; return 1 ;;
  esac
  UI_CANCELLED=0
  printf -v "$destination" '%s' "$value"
}

ui_confirm() {
  local prompt="$1" answer
  read -r -p "$prompt [y/N]: " answer || return 1
  [[ "$answer" =~ ^[Yy]$ ]]
}

ui_pause() {
  printf '\n'
  read -r -p "${UI_DIM}${UI_MUTED}Press Enter to continue...${UI_RESET}" _ || true
}

# Reusable, case-insensitive finder for long read-only output screens.
# The first N lines are retained as table/header context.
ui_finder() {
  local title="$1" data="$2" header_lines="${3:-2}" query=""
  [[ "$header_lines" =~ ^[0-9]+$ ]] || header_lines=0
  if [[ ! -t 0 ]]; then printf '%s\n' "$data"; return 0; fi
  while true; do
    ui_clear
    ui_header
    printf '\n  %s%s%s\n' "$UI_BOLD" "$title" "$UI_RESET"
    ui_finder_render "$data" "$header_lines" "$query"
    printf '\n'
    read -r -p "Find text ${UI_DIM}${UI_MUTED}(case-insensitive; Enter=all; :q=back)${UI_RESET}: " query || return 0
    case "$query" in :q|:Q|:back|:BACK) return 0 ;; esac
  done
}
ui_finder_filter() {
  local data="$1" header_lines="$2" query="$3"
  awk -v h="$header_lines" -v q="$query" 'NR <= h || q == "" || index(tolower($0), tolower(q)) > 0' <<< "$data"
}
ui_finder_render() {
  local data="$1" header_lines="$2" query="$3" count
  count=$(ui_finder_filter "$data" "$header_lines" "$query" | awk -v h="$header_lines" 'NR>h{n++} END{print n+0}')
  ui_finder_filter "$data" "$header_lines" "$query"
  printf '\n  %s%sMatching rows: %s%s\n' "$UI_DIM" "$UI_MUTED" "$count" "$UI_RESET"
}
