# shellcheck shell=bash
# The full-screen menu behind a bare `molarchy` (SPEC §9.11). Plain bash and
# ANSI escapes: arrows or j/k move, Enter or a digit runs, q quits. Each
# command runs as its own molarchy process on the normal screen, so its
# output stays in the scrollback, and then the menu comes back.

# command | label | description
MENU_ITEMS=(
  "check|Check|Scan everything, then pick what to run"
  "clean|Clean|Free up disk space"
  "uninstall|Uninstall|Remove apps and what they leave behind"
  "optimize|Optimize|Check and maintain the system"
  "analyze|Analyze|Explore disk usage"
  "status|Status|Monitor system health"
  "purge|Purge|Clear build artifacts from idle projects"
  "installer|Installers|Remove leftover installers"
  "history|History|See what molarchy has deleted"
)

menu_enter() { printf '\e[?1049h\e[?25l'; }
menu_leave() { printf '\e[?25h\e[?1049l'; }

# menu_status: "8.6 GiB reclaimable · scanned 3h ago", or a hint to scan.
menu_status() {
  local total at age
  if [[ -r $SCAN_FILE ]] && read -r total at < <(jq -r '"\(.totalBytes) \(.generatedAt)"' "$SCAN_FILE" 2>/dev/null); then
    age=$((($(date +%s) - $(date -d "$at" +%s 2>/dev/null || date +%s)) / 60))
    if ((age < 60)); then
      age="${age}m"
    elif ((age < 2880)); then
      age="$((age / 60))h"
    else
      age="$((age / 1440))d"
    fi
    printf '%s reclaimable · scanned %s ago\n' "$(human "$total")" "$age"
  else
    printf 'not scanned yet · Clean runs the first scan\n'
  fi
}

# menu_logo <columns>: MOLARCHY in block letters, stretched to fill the width.
# Each letter is a 5x5 bitmap; its columns are spread over however many
# character cells the terminal leaves for one letter.
menu_logo() {
  awk -v cols="$1" -v on="$C_BOLD$C_GREEN" -v off="$C_RESET" 'BEGIN {
    g["M"] = "#...#|##.##|#.#.#|#...#|#...#"
    g["O"] = ".###.|#...#|#...#|#...#|.###."
    g["L"] = "#....|#....|#....|#....|#####"
    g["A"] = ".###.|#...#|#####|#...#|#...#"
    g["R"] = "####.|#...#|####.|#..#.|#...#"
    g["C"] = ".####|#....|#....|#....|.####"
    g["H"] = "#...#|#...#|#####|#...#|#...#"
    g["Y"] = "#...#|.#.#.|..#..|..#..|..#.."
    word = "MOLARCHY"; n = length(word)
    margin = 2; gap = (cols >= 100) ? 2 : 1
    w = int((cols - 2 * margin - gap * (n - 1)) / n)
    tall = (w >= 18) ? 2 : 1
    for (r = 1; r <= 5; r++) {
      line = sprintf("%*s", margin, "")
      for (i = 1; i <= n; i++) {
        split(g[substr(word, i, 1)], rows, "|")
        for (j = 0; j < w; j++)
          line = line (substr(rows[r], int((j + 0.5) * 5 / w) + 1, 1) == "#" ? "\342\226\210" : " ")
        if (i < n) line = line sprintf("%*s", gap, "")
      }
      for (t = 0; t < tall; t++) print on line off
    }
  }'
}

menu_draw() {
  local selected=$1 status=$2 i cmd label desc cols
  cols=$(tput cols 2>/dev/null || echo "${COLUMNS:-80}")
  printf '\e[H\e[2J\n'
  if ((cols >= 50)); then
    menu_logo "$cols"
    printf '\n  %sDig up the gigabytes your Arch system has been hiding.%s  %s%s%s\n' \
      "$C_DIM" "$C_RESET" "$C_DIM" "$MOLARCHY_VERSION" "$C_RESET"
  else
    printf '  %s%smolarchy%s %s%s%s\n' "$C_BOLD" "$C_GREEN" "$C_RESET" "$C_DIM" "$MOLARCHY_VERSION" "$C_RESET"
    printf '  %sDig up the gigabytes your Arch system has been hiding.%s\n' "$C_DIM" "$C_RESET"
  fi
  printf '  %s%s%s\n\n' "$C_YELLOW" "$status" "$C_RESET"
  for i in "${!MENU_ITEMS[@]}"; do
    IFS='|' read -r cmd label desc <<<"${MENU_ITEMS[$i]}"
    if ((i == selected)); then
      printf '  %s➤ %d. %-12s%s %s\n' "$C_BOLD$C_BLUE" $((i + 1)) "$label" "$C_RESET" "$desc"
    else
      printf '    %d. %-12s %s%s%s\n' $((i + 1)) "$label" "$C_DIM" "$desc" "$C_RESET"
    fi
  done
  printf '\n  %s↑↓ move  ·  Enter select  ·  1-%d jump  ·  U update  ·  Q quit%s\n' \
    "$C_DIM" "${#MENU_ITEMS[@]}" "$C_RESET"
}

# menu_key: one keypress as up, down, enter, quit, update, a digit, or "".
menu_key() {
  local key rest
  IFS= read -rsn1 key || {
    echo quit
    return
  }
  case $key in
    '') echo enter ;;
    $'\e')
      IFS= read -rsn2 -t 0.05 rest || true
      case $rest in
        '[A' | OA) echo up ;;
        '[B' | OB) echo down ;;
        '') echo quit ;;
      esac
      ;;
    k | K) echo up ;;
    j | J) echo down ;;
    q | Q) echo quit ;;
    u | U) echo update ;;
    [1-9]) echo "$key" ;;
  esac
}

# menu_run <command>: leave the menu screen, run it, wait for a key, come back.
menu_run() {
  local cmd=$1 rc=0 flags=()
  dry_run && flags+=(--dry-run)
  [[ ${MOLARCHY_DEBUG:-0} == 1 ]] && flags+=(--debug)
  menu_leave
  # Ctrl-C belongs to the command; the menu survives it.
  trap : INT
  "$SELF" "${flags[@]}" "$cmd" || rc=$?
  trap on_interrupt INT
  # The dashboards fill the screen and leave nothing to read afterwards.
  if [[ $cmd != analyze && $cmd != status ]]; then
    printf '\n%sPress any key to go back to the menu%s' "$C_DIM" "$C_RESET"
    IFS= read -rsn1 _ || true
    printf '\n'
  fi
  menu_enter
  return 0
}

menu() {
  local selected=0 count=${#MENU_ITEMS[@]} key status
  trap menu_leave EXIT
  menu_enter
  status=$(menu_status)
  while :; do
    menu_draw "$selected" "$status"
    key=$(menu_key)
    case $key in
      up) selected=$(((selected - 1 + count) % count)) ;;
      down) selected=$(((selected + 1) % count)) ;;
      quit) break ;;
      update) menu_run update ;;
      enter | [1-9])
        if [[ $key != enter ]]; then
          ((key <= count)) || continue
          selected=$((key - 1))
        fi
        menu_run "${MENU_ITEMS[$selected]%%|*}"
        status=$(menu_status)
        ;;
    esac
  done
}
