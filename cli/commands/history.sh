# shellcheck shell=bash
# molarchy history (SPEC §9.9)

# duration_seconds <"7d" | "24h" | "30m">
duration_seconds() {
  [[ $1 =~ ^([0-9]+)([mhd])$ ]] || return 1
  local n=${BASH_REMATCH[1]}
  case ${BASH_REMATCH[2]} in
    m) echo $((n * 60)) ;;
    h) echo $((n * 3600)) ;;
    d) echo $((n * 86400)) ;;
  esac
}

cmd_history() {
  local since='' cmd_filter='' cutoff=''
  while (($#)); do
    case $1 in
      --since)
        since=${2:?--since needs a duration}
        shift
        ;;
      --since=*) since=${1#*=} ;;
      --cmd)
        cmd_filter=${2:?--cmd needs a command}
        shift
        ;;
      --cmd=*) cmd_filter=${1#*=} ;;
      -h | --help)
        echo "Usage: molarchy history [--json] [--since 7d|24h|30m] [--cmd clean]"
        return 0
        ;;
      *) die "$EXIT_USAGE" "history: unknown option '$1'" ;;
    esac
    shift
  done

  if [[ -n $since ]]; then
    local secs
    secs=$(duration_seconds "$since") || die "$EXIT_USAGE" "--since takes a duration like 7d, 24h or 30m"
    cutoff=$(date -u -d "@$(($(date +%s) - secs))" +%Y-%m-%dT%H:%M:%SZ)
  fi

  # shellcheck disable=SC2016 # jq variables, not shell
  local filter='select(($cutoff == "" or .ts >= $cutoff) and ($cmd == "" or .cmd == $cmd))'
  local logs=()
  [[ -s $OPLOG_FILE.1 ]] && logs+=("$OPLOG_FILE.1")
  [[ -s $OPLOG_FILE ]] && logs+=("$OPLOG_FILE")

  if ((${#logs[@]} == 0)); then
    [[ ${MOLARCHY_JSON:-0} == 1 ]] || say "No history yet."
    return 0
  fi

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    cat -- "${logs[@]}" | jq -c --arg cutoff "$cutoff" --arg cmd "$cmd_filter" "$filter"
    return 0
  fi

  local rows
  rows=$(cat -- "${logs[@]}" | jq -s -r --arg cutoff "$cutoff" --arg cmd "$cmd_filter" "
    map($filter) | group_by(.run) | sort_by(.[0].ts) | .[]
    | [ (.[0].ts | sub(\"T\"; \" \") | sub(\":[0-9]{2}Z$\"; \"\")),
        .[0].cmd,
        (map(select(.result == \"ok\")) | length),
        (map(select(.result == \"ok\") | .bytes) | add // 0),
        (map(select(.result == \"failed\")) | length) ] | @tsv")
  if [[ -z $rows ]]; then
    say "No history in that range."
    return 0
  fi

  say "  ${C_BLUE}${C_BOLD}$(printf '%-17s %-8s %6s %12s' When Command Items Freed)${C_RESET}"
  local when cmd items bytes failed
  while IFS=$'\t' read -r when cmd items bytes failed; do
    local extra=''
    ((failed > 0)) && extra="  ${C_RED}${failed} failed${C_RESET}"
    say "  $(printf '%-17s %-8s %6s %12s' "$when" "$cmd" "$items" "$(human "$bytes")")$extra"
  done <<<"$rows"
}
