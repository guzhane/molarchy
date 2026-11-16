# shellcheck shell=bash
# molarchy check: dry-run everything, show one report, then run what you pick.
# Each part is the real command run as `--dry-run --json`, so the report can
# never disagree with what that command would go on to do.

check_usage() {
  cat <<'EOF_USAGE'
Usage: molarchy check [-y] [--json]

Runs clean, purge, installer and optimize as dry runs and shows one report of
what each would do. On a terminal you then pick which to run for real; each
still shows its own checklist. --yes runs them all with their defaults.
EOF_USAGE
}

# check_part <command>: the command's dry-run JSON, or {} if it failed.
check_part() {
  local out
  if out=$(DRY_RUN=0 ASSUME_YES=0 "$SELF" "$1" --dry-run --json 2>/dev/null) && jq -e . <<<"$out" >/dev/null 2>&1; then
    printf '%s\n' "$out"
  else
    warn "could not check $1"
    echo '{}'
  fi
}

# bar <value> <max> <width>: a filled/empty meter.
bar() {
  local value=$1 max=$2 width=$3 fill=0 i out=''
  ((max > 0)) && fill=$(((value * width + max / 2) / max))
  ((value > 0 && fill == 0)) && fill=1
  ((fill > width)) && fill=$width
  for ((i = 0; i < fill; i++)); do out+='█'; done
  out+=$C_DIM
  for ((i = fill; i < width; i++)); do out+='░'; done
  printf '%s%s' "$out" "$C_RESET"
}

# section <title> <amount> [hint]: a heading with its subtotal on the right.
section() {
  say ""
  say "  ${C_BOLD}${C_BLUE}$(printf '%-48s' "$1")${C_RESET} ${C_BOLD}$(printf '%10s' "$2")${C_RESET}   ${C_DIM}${3:-}${C_RESET}"
}

# check_report: the human report. Reads the caller's clean, purge, installer,
# optimize, *_bytes, tasks and total. Only what a command would take with its
# defaults is counted; everything else is shown dimmed as optional.
check_report() {
  local used size pct label bytes note counted sized max result detail mark
  read -r size used < <(df --output=size,used -B1 -- "$HOME" | tail -n1)
  pct=$((total * 100 / (used > 0 ? used : 1)))

  say ""
  say "  ${C_BOLD}Disk${C_RESET}  $(bar "$used" "$size" 40)  $(human "$used") used of $(human "$size")"
  say "  ${C_BOLD}${C_GREEN}You can free $(human "$total")${C_RESET}  ${C_DIM}($pct% of what is in use)${C_RESET}"

  section "Clean" "$(human "$clean_bytes")" "caches, logs and leftovers"
  max=$(jq '[.categories[]? | select(.status == "ok") | .bytes] | max // 0' <<<"$clean")
  while IFS=$'\x1f' read -r label bytes note counted sized; do
    if [[ $counted == true ]]; then
      say "    $(printf '%-24s' "$label") $(bar "$bytes" "$max" 20) $(printf '%10s' "$(human "$bytes")")   ${C_DIM}$note${C_RESET}"
    else
      [[ $sized == true ]] && bytes=$(human "$bytes") || bytes='?'
      say "    ${C_DIM}$(printf '%-24s' "$label") $(printf '%-20s' "optional, not counted") $(printf '%10s' "$bytes")   $note${C_RESET}"
    fi
  done < <(jq -r '[.categories[]? | select(.status == "ok")] | sort_by([(.defaultSelected | not), -.bytes])[]
    | [.label, .bytes, (.note // ""), .defaultSelected, .sized] | map(tostring) | join("\u001f")' <<<"$clean")

  section "Purge" "$(human "$purge_bytes")" \
    "$(jq -r '"build artifacts in \([.projects[]? | select(any(.artifacts[]; .selected))] | length) idle projects"' <<<"$purge")"
  bytes=$(jq '[.projects[]?.artifacts[] | select(.selected | not) | .bytes] | add // 0' <<<"$purge")
  ((bytes > 0)) && say "    ${C_DIM}$(printf '%-24s' "Active projects") $(printf '%-20s' "optional, not counted") $(printf '%10s' "$(human "$bytes")")   worked on in the last $(cfg purge_idle_days) days${C_RESET}"

  section "Installers" "$(human "$installer_bytes")" \
    "$(jq -r '"\([.files[]? | select(.selected)] | length) old installer files in Downloads"' <<<"$installer")"

  section "Optimize" "$tasks tasks" "maintenance; frees no disk space"
  while IFS=$'\x1f' read -r label result detail; do
    case $result in
      would-run) mark="${C_BLUE}●${C_RESET} $(printf '%-24s' "$label") ${C_DIM}ready to run${C_RESET}" ;;
      done) mark="${C_GREEN}✓${C_RESET} $(printf '%-24s' "$label") ${C_DIM}$detail${C_RESET}" ;;
      failed) mark="${C_RED}✗${C_RESET} $(printf '%-24s' "$label") $detail" ;;
      *) continue ;;
    esac
    say "    $mark"
  done < <(jq -r '.tasks[]? | [.label, .result, (.detail // .reason // "")] | join("\u001f")' <<<"$optimize")
}

cmd_check() {
  case ${1:-} in
    -h | --help)
      check_usage
      return 0
      ;;
    ?*) die "$EXIT_USAGE" "check: unknown option '$1'" ;;
  esac

  # Fail closed here too, before four child runs each say the same thing.
  whitelist_load

  local part progress=0 clean purge installer optimize
  [[ -t 2 && ${MOLARCHY_JSON:-0} != 1 && ${MOLARCHY_QUIET:-0} != 1 ]] && progress=1
  for part in clean purge installer optimize; do
    ((progress)) && printf '\r\e[2K%sChecking %s…%s' "$C_DIM" "$part" "$C_RESET" >&2
    printf -v "$part" '%s' "$(check_part "$part")"
  done
  ((progress)) && printf '\r\e[2K' >&2

  # What each command would take with its defaults (--yes), in bytes.
  local clean_bytes purge_bytes installer_bytes tasks total report
  clean_bytes=$(jq '[.categories[]? | select(.status == "ok" and .defaultSelected) | .bytes] | add // 0' <<<"$clean")
  purge_bytes=$(jq '[.projects[]?.artifacts[] | select(.selected) | .bytes] | add // 0' <<<"$purge")
  installer_bytes=$(jq '[.files[]? | select(.selected) | .bytes] | add // 0' <<<"$installer")
  tasks=$(jq '[.tasks[]? | select(.result == "would-run")] | length' <<<"$optimize")
  total=$((clean_bytes + purge_bytes + installer_bytes))

  report=$(jq -nc --argjson clean "$clean" --argjson purge "$purge" --argjson installer "$installer" \
    --argjson optimize "$optimize" --argjson total "$total" --arg at "$(now_iso)" \
    '{schema: 1, mode: "check", generatedAt: $at, totalBytes: $total,
      clean: $clean, purge: $purge, installer: $installer, optimize: $optimize}')

  [[ ${MOLARCHY_JSON:-0} == 1 ]] || check_report

  # What there is to run, as "command<TAB>menu line".
  local -a offers=()
  ((clean_bytes > 0)) || [[ $(jq '[.categories[]? | select(.status == "ok")] | length' <<<"$clean") == 0 ]] ||
    clean_bytes=-1
  ((clean_bytes != 0)) && offers+=("clean"$'\t'"Clean        $( ((clean_bytes > 0)) && echo "free $(human "$clean_bytes")" || echo "optional categories only")")
  [[ $(jq '[.projects[]?.artifacts[]] | length' <<<"$purge") != 0 ]] &&
    offers+=("purge"$'\t'"Purge        free $(human "$purge_bytes") of build artifacts")
  [[ $(jq '.files // [] | length' <<<"$installer") != 0 ]] &&
    offers+=("installer"$'\t'"Installers   free $(human "$installer_bytes")")
  ((tasks > 0)) && offers+=("optimize"$'\t'"Optimize     run $tasks maintenance tasks")

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    printf '%s\n' "$report"
  fi
  if ((${#offers[@]} == 0)); then
    say ""
    say "Nothing to do."
    return 0
  fi
  if dry_run || { ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; }; then
    [[ ${MOLARCHY_JSON:-0} == 1 ]] || say ""
    [[ ${MOLARCHY_JSON:-0} == 1 ]] || say "${C_DIM}Nothing was changed. Run clean, purge, installer or optimize to act on this.${C_RESET}"
    return 0
  fi

  local -a chosen=() flags=()
  local offer
  if [[ ${ASSUME_YES:-0} == 1 ]]; then
    for offer in "${offers[@]}"; do chosen+=("${offer%%$'\t'*}"); done
    flags=(--yes)
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && flags+=(--quiet)
  else
    local picked lines=()
    for offer in "${offers[@]}"; do lines+=("${offer#*$'\t'}"); done
    say ""
    picked=$(pick_many "Run which? Each one shows its own list before it changes anything." '*' "${lines[@]}") ||
      exit "$EXIT_CANCELLED"
    for offer in "${offers[@]}"; do
      grep -qxF -- "${offer#*$'\t'}" <<<"$picked" && chosen+=("${offer%%$'\t'*}")
    done
  fi
  ((${#chosen[@]})) || {
    say "Nothing selected."
    return 0
  }

  local rc=0
  for part in "${chosen[@]}"; do
    say ""
    say "${C_BOLD}── molarchy $part ──${C_RESET}"
    # 4 is the user backing out of that command's own prompt: carry on.
    # No rescan after each command: it would hold the lock the next one
    # needs. One rescan follows the last.
    if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
      MOLARCHY_NO_RESCAN=1 "$SELF" "${flags[@]}" "$part" >/dev/null || rc=$?
    else
      MOLARCHY_NO_RESCAN=1 "$SELF" "${flags[@]}" "$part" || rc=$?
    fi
    ((rc == EXIT_CANCELLED)) && rc=0
  done
  background_rescan
  ((rc == 0)) || return "$EXIT_PARTIAL"
}
