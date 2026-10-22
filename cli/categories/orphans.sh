# shellcheck shell=bash
# Packages installed as dependencies that nothing needs any more.
# Reviewed one by one before removal.

CATEGORY_ID=orphans
CATEGORY_LABEL="Orphaned packages"
CATEGORY_GROUP=system
CATEGORY_ROOT=1
CATEGORY_REVIEW=1
CATEGORY_ORDER=20

category_detect() {
  has pacman && return 0
  REASON="pacman not found"
  return 1
}

category_scan() {
  local name size
  while IFS=$'\t' read -r name size; do
    add_item_bytes "$(parse_iec_with_space "$size")" "pkg:$name" "$name"
  done < <(pacman -Qtdq 2>/dev/null | xargs -r pacman -Qi -- 2>/dev/null |
    awk -F': ' '/^Name/ { n = $2 } /^Installed Size/ { print n "\t" $2 }')
  NOTE="${#ITEMS[@]} packages"
}

category_clean() {
  local pkgs
  mapfile -t pkgs < <(item_paths | sed 's/^pkg://')
  ((${#pkgs[@]})) || return 0
  root_run orphans-remove "${pkgs[@]}"
}
