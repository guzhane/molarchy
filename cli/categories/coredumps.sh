# shellcheck shell=bash
# Core dumps kept by systemd-coredump after crashes.

CATEGORY_ID=coredumps
CATEGORY_LABEL="Core dumps"
CATEGORY_GROUP=system
CATEGORY_ROOT=1
CATEGORY_ORDER=40

coredump_dir() { printf '%s\n' "${MOLARCHY_COREDUMP_DIR:-/var/lib/systemd/coredump}"; }

category_detect() {
  [[ -d $(coredump_dir) ]] && return 0
  REASON="no systemd-coredump directory"
  return 1
}

category_scan() {
  local dir files
  dir=$(coredump_dir)
  mapfile -t files < <(find "$dir" -mindepth 1 -maxdepth 1 -type f -name 'core.*' 2>/dev/null)
  ((${#files[@]})) || return 0
  add_item_bytes "$(bytes_of "${files[@]}")" "coredump:all" "core dumps"
  # core.<program>.<uid>.<boot>.<pid>.<time>.zst: name the worst offenders.
  NOTE="${#files[@]} dumps: $(printf '%s\n' "${files[@]##*/}" | cut -d. -f2 |
    sort | uniq -c | sort -rn | head -n 2 | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $2 }')"
}

category_clean() { root_run coredumps-clear; }
