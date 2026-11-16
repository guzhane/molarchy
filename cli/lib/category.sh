# shellcheck shell=bash
# Helpers available to category files (SPEC §7.1).
#
# A category fills ITEMS with "bytes<TAB>path<TAB>label" records. BYTES
# defaults to their sum. Paths that are not real files (docker:images) are
# fine as long as category_clean sets BYTES_FREED itself.

ITEMS=()
BYTES=''
NOTE=''
REASON=''
BYTES_FREED=''
UNSIZED=0 # 1: there is something to clean but its size can't be known (snapshots)

# add_item <path> [label]: measure and record a path if it has any size.
add_item() {
  local bytes
  bytes=$(bytes_of "$1")
  ((bytes > 0)) || return 0
  ITEMS+=("$bytes"$'\t'"$1"$'\t'"${2:-}")
}

# add_item_bytes <bytes> <path> [label]
add_item_bytes() {
  (($1 > 0)) || return 0
  ITEMS+=("$1"$'\t'"$2"$'\t'"${3:-}")
}

# add_children <dir> [label]: one item per direct child, sized in one du call.
add_children() {
  local dir=$1 label=${2:-} bytes path
  [[ -d $dir ]] || return 0
  while IFS=$'\t' read -r bytes path; do
    ((bytes > 0)) && ITEMS+=("$bytes"$'\t'"$path"$'\t'"${label:-${path##*/}}")
  done < <(find -P "$dir" -mindepth 1 -maxdepth 1 -print0 |
    xargs -0r du -s -B1 -x -- 2>/dev/null)
}

item_paths() {
  local item rest
  for item in "${ITEMS[@]}"; do
    rest=${item#*$'\t'}
    printf '%s\n' "${rest%%$'\t'*}"
  done
}

item_labels() {
  local item
  for item in "${ITEMS[@]}"; do
    printf '%s\n' "${item##*$'\t'}"
  done
}

# remove_items: safe_remove every recorded path.
remove_items() {
  local path rc=0
  while IFS= read -r path; do
    safe_remove "$path" || rc=1
  done < <(item_paths)
  return $rc
}

# top_labels <n>: the n largest distinct labels, comma separated.
top_labels() {
  printf '%s\n' "${ITEMS[@]}" | sort -t$'\t' -k1,1nr | cut -f3 |
    awk 'NF && !seen[$0]++' | head -n "$1" | paste -sd, - | sed 's/,/, /g'
}

# glob_paths <pattern>...: print the paths that exist (globs expanded).
glob_paths() {
  local pattern p IFS=
  for pattern in "$@"; do
    for p in $pattern; do
      [[ -e $p ]] && printf '%s\n' "$p"
    done
  done
}

process_running() { pgrep -u "$EUID" -x "$1" >/dev/null 2>&1; }

# root_run <action> [args...]: run one molarchy-root action as root (SPEC §6.4).
# The caller already ran root_auth, so sudo never prompts here.
# Adds the helper's bytesFreed to BYTES_FREED.
root_run() {
  local out line ok bytes error
  if dry_run; then
    debug "dry run: would run molarchy-root $*"
    return 0
  fi
  interrupted && return 1
  BYTES_FREED=${BYTES_FREED:-0}
  out=$(uninterrupted root_helper "$@" 2>&1)
  line=$(grep '^{' <<<"$out" | tail -n1)
  ok=$(jq -r '.ok // false' <<<"$line" 2>/dev/null)
  bytes=$(jq -r '.bytesFreed // 0' <<<"$line" 2>/dev/null)
  error=$(jq -r '.error // empty' <<<"$line" 2>/dev/null)
  if [[ $ok == true ]]; then
    BYTES_FREED=$((${BYTES_FREED:-0} + ${bytes:-0}))
    oplog_write root "$*" "${bytes:-0}" ok
    return 0
  fi
  error=${error:-$(tail -n1 <<<"$out")}
  oplog_write root "$*" 0 failed "$error"
  warn "$CATEGORY_LABEL: $error"
  return 1
}

# parse_iec_with_space <"12.00 MiB" | "512.00 B"> -> bytes
parse_iec_with_space() {
  local v=${1// /}
  v=${v%B}
  numfmt --from=iec "${v%i}" 2>/dev/null || echo 0
}
