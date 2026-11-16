# shellcheck shell=bash
# Checklists, through gum.
#
#   chosen=$(pick_many "Clean which?" "$preticked" "${items[@]}") || exit "$EXIT_CANCELLED"
#
# preticked is a newline-separated list of items, or "*" for all. Prints the
# chosen items, one per line; returns non-zero when cancelled.
#
# The header names the keys because gum's own hint says space, and space does
# not toggle in gum 2.0 on terminals that speak the kitty keyboard protocol;
# x and tab do. gum's default prefixes also draw ticked and unticked items
# almost alike, hence the boxes. An item containing a comma cannot be
# preticked (gum splits --selected on commas); it just starts unticked.

pick_many() {
  local header=$1 pre=$2
  shift 2
  [[ $pre == '*' ]] || pre=$(paste -sd, - <<<"$pre")
  gum choose --no-limit --no-show-help \
    --cursor-prefix "[ ] " --unselected-prefix "[ ] " --selected-prefix "[✓] " \
    --header "$header  (x ticks · a all · enter confirms · esc cancels)" \
    --selected="$pre" "$@"
}
