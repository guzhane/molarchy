# shellcheck shell=bash
# Whitelist (SPEC §4). Entries are absolute or ~ paths, optionally with globs.
# Note that in bash patterns `*` also matches `/`, so `~/.cache/*` protects the
# whole tree; `**` is accepted and means the same.
#
# Fail closed: a whitelist that exists but cannot be read or parsed stops the
# run with EXIT_WHITELIST. Loaded entries are exported newline-separated in
# MOLARCHY_WHITELIST_ENTRIES for category subprocesses.

WHITELIST=()

whitelist_expand() {
  local entry=$1
  [[ $entry == "~" ]] && entry=$HOME
  # shellcheck disable=SC2088 # matching a literal ~ on purpose
  [[ $entry == "~/"* ]] && entry=$HOME/${entry#"~/"}
  entry=${entry//\*\*/*}
  [[ $entry == /* && $entry != *$'\n'* ]] || return 1
  [[ $entry == / ]] || entry=${entry%/}
  printf '%s\n' "$entry"
}

whitelist_load() {
  WHITELIST=()
  local line entry n=0
  if [[ -e $WHITELIST_FILE ]]; then
    [[ -r $WHITELIST_FILE && -f $WHITELIST_FILE ]] ||
      die "$EXIT_WHITELIST" "cannot read whitelist $WHITELIST_FILE; refusing to run without it"
    while IFS= read -r line || [[ -n $line ]]; do
      ((++n))
      line=${line#"${line%%[![:space:]]*}"}
      line=${line%"${line##*[![:space:]]}"}
      [[ -z $line || $line == \#* ]] && continue
      entry=$(whitelist_expand "$line") ||
        die "$EXIT_WHITELIST" "$WHITELIST_FILE:$n: '$line' is not an absolute or ~ path"
      WHITELIST+=("$entry")
    done <"$WHITELIST_FILE"
  fi
  MOLARCHY_WHITELIST_ENTRIES=$(printf '%s\n' "${WHITELIST[@]}")
  export MOLARCHY_WHITELIST_ENTRIES
}

whitelist_from_env() {
  WHITELIST=()
  [[ -n ${MOLARCHY_WHITELIST_ENTRIES:-} ]] || return 0
  mapfile -t WHITELIST <<<"$MOLARCHY_WHITELIST_ENTRIES"
}

# whitelist_protects <path>: the path or one of its ancestors matches an entry.
whitelist_protects() {
  local path=$1 pattern p
  ((${#WHITELIST[@]})) || return 1
  for pattern in "${WHITELIST[@]}"; do
    p=$path
    while :; do
      # shellcheck disable=SC2053 # unquoted on purpose: glob match
      [[ $p == $pattern ]] && return 0
      [[ $p == / || -z $p ]] && break
      p=${p%/*}
      [[ -n $p ]] || p=/
    done
  done
  return 1
}

# whitelist_has_descendant <dir>: some entry protects something inside dir, so
# dir must be cleaned around it rather than removed whole.
whitelist_has_descendant() {
  local dir=$1 pattern prefix child
  for pattern in "${WHITELIST[@]}"; do
    prefix=${pattern%%[*?[]*}
    [[ $prefix == "$dir/"* ]] && return 0
    # A glob rooted above dir may still match below it; check for real.
    if [[ $prefix != "$pattern" && ($dir == "$prefix"* || $dir/ == "$prefix") ]]; then
      while IFS= read -r -d '' child; do
        # shellcheck disable=SC2053
        [[ $child == $pattern ]] && return 0
      done < <(find -P "$dir" -mindepth 1 -print0 2>/dev/null)
    fi
  done
  return 1
}

whitelist_cmd() {
  local action=${1:-edit} path
  mkdir -p "$CONFIG_DIR"
  case $action in
    edit) exec "${EDITOR:-nano}" "$WHITELIST_FILE" ;;
    list) [[ -e $WHITELIST_FILE ]] && grep -v '^[[:space:]]*\(#\|$\)' "$WHITELIST_FILE" || true ;;
    add)
      [[ -n ${2:-} ]] || die "$EXIT_USAGE" "usage: molarchy clean --whitelist add <path>"
      path=$(realpath -sm -- "${2/#\~/$HOME}")
      grep -qxF -- "$path" "$WHITELIST_FILE" 2>/dev/null || printf '%s\n' "$path" >>"$WHITELIST_FILE"
      say "Protected $path"
      ;;
    rm)
      [[ -n ${2:-} ]] || die "$EXIT_USAGE" "usage: molarchy clean --whitelist rm <path>"
      path=$(realpath -sm -- "${2/#\~/$HOME}")
      [[ -e $WHITELIST_FILE ]] || return 0
      local tmp
      tmp=$(mktemp "$WHITELIST_FILE.XXXXXX")
      grep -vxF -- "$path" "$WHITELIST_FILE" >"$tmp" || true
      mv -- "$tmp" "$WHITELIST_FILE"
      say "Unprotected $path"
      ;;
    *) die "$EXIT_USAGE" "unknown whitelist action '$action' (edit, list, add, rm)" ;;
  esac
}
