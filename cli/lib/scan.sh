# shellcheck shell=bash
# Discovering, scanning and rendering categories (SPEC §7, §8.1, §9.1–9.2).

CATEGORY_TIMEOUT=${MOLARCHY_CATEGORY_TIMEOUT:-30}
RUNNER=$LIB_DIR/run-category

# id -> newline-separated item paths picked in a review (clean only).
declare -gA SELECTION=()

category_files() {
  local f
  for f in "$CATEGORIES_DIR"/*.sh; do
    [[ -e $f ]] && printf '%s\n' "$f"
  done
}

category_ids() {
  local f
  while IFS= read -r f; do
    f=${f##*/}
    printf '%s\n' "${f%.sh}"
  done < <(category_files)
}

# select_categories <only-csv> <except-csv>: print the ids to run, in file order.
# Unknown ids are a usage error. exclude_categories from config adds to except.
select_categories() {
  local only=$1 except=$2 id
  local -A known=() want=() drop=()
  while IFS= read -r id; do known[$id]=1; done < <(category_ids)

  local list
  list="$except,$(cfg exclude_categories)"
  for id in ${only//,/ } ${list//,/ }; do
    [[ -n ${known[$id]:-} ]] || die "$EXIT_USAGE" "unknown category '$id' (see: molarchy clean --list)"
  done
  for id in ${only//,/ }; do want[$id]=1; done
  for id in ${list//,/ }; do drop[$id]=1; done

  while IFS= read -r id; do
    [[ -n $only && -z ${want[$id]:-} ]] && continue
    [[ -n ${drop[$id]:-} ]] && continue
    printf '%s\n' "$id"
  done < <(category_ids)
}

# run_categories <scan|clean> <id>...: run each category and print a JSON array.
# Scans run in parallel; cleans run one at a time, in order.
run_categories() {
  local op=$1 id tmp rc
  local -a gentle=() pids=() ran=()
  shift
  tmp=$(mktemp -d)

  # A scan is background work: lowest CPU and disk priority (SPEC §13).
  has nice && gentle+=(nice -n 10)
  has ionice && gentle+=(ionice -c3)

  # This runs in a command substitution, where the caller's INT trap is gone.
  if [[ $op == scan ]]; then
    # timeout puts each scan in its own process group, out of Ctrl-C's reach.
    trap 'kill "${pids[@]}" 2>/dev/null; rm -rf -- "$tmp"; exit 130' INT # safety: own temp dir
  else
    # Let the category in hand finish, then stop before the next one.
    trap 'INTERRUPTED=1' INT
  fi

  for id in "$@"; do
    interrupted && break
    ran+=("$id")
    if [[ $op == scan ]]; then
      # 9>&-: a scan that outlives us must not keep holding the run lock.
      timeout "$CATEGORY_TIMEOUT" "${gentle[@]}" "$RUNNER" scan "$CATEGORIES_DIR/$id.sh" \
        >"$tmp/$id.json" 2>"$tmp/$id.err" 9>&- &
      pids+=($!)
      echo $! >"$tmp/$id.pid"
    else
      if [[ -n ${SELECTION[$id]+x} ]]; then
        MOLARCHY_SELECTION=${SELECTION[$id]} "$RUNNER" clean "$CATEGORIES_DIR/$id.sh" >"$tmp/$id.json" 2>"$tmp/$id.err"
      else
        "$RUNNER" clean "$CATEGORIES_DIR/$id.sh" >"$tmp/$id.json" 2>"$tmp/$id.err"
      fi
      echo $? >"$tmp/$id.rc"
      progress_line "$tmp/$id.json"
    fi
  done

  set -- "${ran[@]}"
  for id in "$@"; do
    if [[ -e $tmp/$id.pid ]]; then
      wait "$(<"$tmp/$id.pid")"
      echo $? >"$tmp/$id.rc"
    fi
    rc=$(<"$tmp/$id.rc")
    if [[ -s $tmp/$id.err ]]; then
      sed "s/^/[$id] /" "$tmp/$id.err" >&2
    fi
    if ! jq -e . "$tmp/$id.json" >/dev/null 2>&1; then
      local status=error reason
      reason=$(grep -v '^debug' "$tmp/$id.err" | tail -n1)
      if ((rc == 124)); then
        status=timeout reason="no result after ${CATEGORY_TIMEOUT}s"
      fi
      "$RUNNER" meta "$CATEGORIES_DIR/$id.sh" 2>/dev/null |
        jq -c --arg s "$status" --arg r "${reason:-crashed}" '.status = $s | .reason = $r' >"$tmp/$id.json"
    fi
  done

  for id in "$@"; do cat "$tmp/$id.json"; done | jq -s -c 'sort_by(.order)'
  rm -rf -- "$tmp" # safety: own temp dir
}

# progress_line <category-json>: one ✓/✗ line while cleaning. Goes to stderr:
# stdout of run_categories is the JSON result.
progress_line() {
  [[ ${MOLARCHY_JSON:-0} == 1 ]] && return 0
  jq -r '[.label, (.bytesFreed // 0), (.result // .status), (.reason // "")] | map(tostring) | join("\u001f")' "$1" 2>/dev/null |
    while IFS=$'\x1f' read -r label freed result reason; do
      if [[ $result == cleaned ]]; then
        say "  ${C_GREEN}✓${C_RESET} $(printf '%-26s' "$label") $(printf '%10s' "$(human "$freed")")" >&2
      else
        say "  ${C_RED}✗${C_RESET} $(printf '%-26s' "$label") ${C_DIM}${reason:-$result}${C_RESET}" >&2
      fi
    done
}

# scan_envelope <mode> <categories-json> [extra-json]: wrap results (SPEC §8.1).
scan_envelope() {
  local extra=${3:-'{}'}
  jq -c --arg mode "$1" --arg version "$MOLARCHY_VERSION" --argjson schema "$MOLARCHY_SCHEMA" \
    --arg at "$(now_iso)" --arg host "$(uname -n)" --argjson ms "${SCAN_MS:-0}" \
    --argjson omarchy "$([[ -d ${OMARCHY_PATH:-/usr/share/omarchy} ]] && echo true || echo false)" \
    --argjson extra "$extra" '
    {schema: $schema, version: $version, mode: $mode, generatedAt: $at, durationMs: $ms,
     host: $host, omarchy: $omarchy,
     totalBytes: (map(select(.status == "ok") | .bytes) | add // 0),
     categories: .} + $extra' <<<"$2"
}

# write_scan_cache <envelope-json>: atomic, 0600 (SPEC §8.1).
write_scan_cache() {
  local tmp
  (
    umask 077
    mkdir -p "$CACHE_DIR"
  )
  tmp=$(mktemp "$SCAN_FILE.XXXXXX")
  printf '%s\n' "$1" >"$tmp"
  mv -f -- "$tmp" "$SCAN_FILE"
}

# render_table <envelope-json> <verbose 0|1>
render_table() {
  local json=$1 verbose=$2 group title
  local -A titles=([system]="System" [developer]="Developer" [desktop]="Desktop")
  for group in system developer desktop; do
    title=${titles[$group]}
    local rows
    rows=$(jq -r --arg g "$group" --argjson v "$verbose" '
      .categories[] | select(.group == $g)
      | select(.status == "ok" or $v == 1)
      | [.label, .status, .bytes, (.note // ""), (.reason // ""), (if .sized == false then "no" else "yes" end)]
      | map(tostring) | join("\u001f")' <<<"$json")
    [[ -n $rows ]] || continue
    say ""
    say "  ${C_BLUE}${C_BOLD}${title}${C_RESET}"
    # \x1f, not tab: read merges runs of whitespace delimiters, so an empty
    # column would shift every field after it.
    while IFS=$'\x1f' read -r label status bytes note reason sized; do
      if [[ $status == ok ]]; then
        local size
        size=$(human "$bytes")
        [[ $sized == yes ]] || size='?'
        say "  $(printf '%-26s' "$label") $(printf '%11s' "$size")   ${C_DIM}${note}${C_RESET}"
      else
        say "  ${C_DIM}$(printf '%-26s' "$label") $(printf '%11s' "$status")   ${reason}${C_RESET}"
      fi
    done <<<"$rows"
  done
  say ""
  say "  ${C_BOLD}$(printf '%-26s' Reclaimable) ${C_GREEN}$(printf '%11s' "$(human "$(jq .totalBytes <<<"$json")")")${C_RESET}"
}

# background_rescan: refresh scan.json after something was deleted, without
# making the user wait for it.
background_rescan() {
  [[ ${MOLARCHY_NO_RESCAN:-0} == 1 ]] && return 0
  dry_run && return 0
  (DRY_RUN=0 ASSUME_YES=0 MOLARCHY_JSON=0 "$SELF" scan --quiet >/dev/null 2>&1 9>&- &)
}
