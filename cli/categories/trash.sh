# shellcheck shell=bash
# The desktop Trash in your home directory.

CATEGORY_ID=trash
CATEGORY_LABEL="Trash"
CATEGORY_GROUP=desktop
CATEGORY_ORDER=130

trash_dir() { printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/Trash"; }

category_detect() {
  [[ -d $(trash_dir) ]] && return 0
  REASON="no trash directory"
  return 1
}

category_scan() {
  local dir count
  dir=$(trash_dir)
  add_item "$dir/files"
  add_item "$dir/info"
  count=$(find "$dir/files" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)
  NOTE="$count items"
}

category_clean() {
  local dir
  dir=$(trash_dir)
  safe_remove_contents "$dir/files" || return 1
  safe_remove_contents "$dir/info"
}
