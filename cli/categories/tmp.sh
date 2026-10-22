# shellcheck shell=bash
# Old files in /var/tmp, which survives reboots. Service-private directories
# are left alone. Files you can't read are cleaned but not counted.

CATEGORY_ID=tmp
CATEGORY_LABEL="Old temp files"
CATEGORY_GROUP=system
CATEGORY_ROOT=1
CATEGORY_ORDER=50

vartmp_dir() { printf '%s\n' "${MOLARCHY_VARTMP_DIR:-/var/tmp}"; }

category_detect() {
  [[ -d $(vartmp_dir) ]] && return 0
  REASON="no /var/tmp"
  return 1
}

category_scan() {
  local days bytes count
  days=$(cfg tmp_age_days)
  read -r count bytes < <(find "$(vartmp_dir)" -xdev -mindepth 1 -name 'systemd-private-*' -prune \
    -o -type f -atime +"$days" -mtime +"$days" -printf '%b\n' 2>/dev/null |
    awk '{ n++; s += $1 * 512 } END { printf "%d %d\n", n, s }')
  add_item_bytes "$bytes" "vartmp:old" "old files"
  NOTE="$count files older than $days days"
}

category_clean() { root_run tmp-clear "$(cfg tmp_age_days)"; }
