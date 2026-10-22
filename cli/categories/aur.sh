# shellcheck shell=bash
# AUR helper build directories: sources and built packages from yay and paru.

CATEGORY_ID=aur
CATEGORY_LABEL="AUR build cache"
CATEGORY_GROUP=developer
CATEGORY_ORDER=70

aur_roots() {
  local cache=${XDG_CACHE_HOME:-$HOME/.cache} d
  for d in "$cache/yay" "$cache/paru/clone"; do
    [[ -d $d ]] && printf '%s\n' "$d"
  done
}

category_detect() {
  [[ -n $(aur_roots) ]] && return 0
  REASON="no yay or paru cache"
  return 1
}

category_scan() {
  local root
  while IFS= read -r root; do
    add_children "$root"
  done < <(aur_roots)
  NOTE="${#ITEMS[@]} packages"
}

category_clean() { remove_items; }
