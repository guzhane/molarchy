# shellcheck shell=bash
# molarchy clean (SPEC §9.1)

clean_usage() {
  cat <<'EOF'
Usage: molarchy clean [-n] [-y] [--json] [--only id,...] [--except id,...] [--verbose]
       molarchy clean --list
       molarchy clean --whitelist [edit | list | add <path> | rm <path>]

Scans every category, shows what each would free, then lets you pick.
  --only, --except   limit to (or skip) these category ids
  --verbose          also show empty and unavailable categories
  --list             list category ids
  -y, --yes          clean the categories ticked by default (or all of --only)
EOF
}

# disk_free: free bytes on the filesystem holding $HOME.
disk_free() { df --output=avail -B1 -- "$HOME" | tail -n1 | tr -d ' '; }

scan_progress() {
  [[ -t 2 && ${MOLARCHY_JSON:-0} != 1 && ${MOLARCHY_QUIET:-0} != 1 ]] || return 0
  if [[ $1 == start ]]; then
    printf '%sScanning %d categories…%s' "$C_DIM" "$2" "$C_RESET" >&2
  else
    printf '\r\e[2K' >&2
  fi
}

# scan_selected <ids...>: scan and print the envelope JSON.
scan_selected() {
  local start json
  start=$(date +%s%3N)
  scan_progress start "$#"
  json=$(run_categories scan "$@")
  scan_progress stop
  SCAN_MS=$(($(date +%s%3N) - start))
  scan_envelope scan "$json"
}

# review_items <scan-json> <picked-array-name>: for review categories, pick
# individual items (SPEC §9.1 step 5). --yes takes them all. A category left
# with no items is dropped from the picked list.
review_items() {
  local scan=$1 id display chosen paths
  local -n ids=$2
  local keep=()
  for id in "${ids[@]}"; do
    if ! jq -e --arg id "$id" '.categories[] | select(.id == $id) | .review' <<<"$scan" >/dev/null ||
      [[ ${ASSUME_YES:-0} == 1 ]] || ! interactive; then
      keep+=("$id")
      continue
    fi
    # "<display>\x1f<path>" per item; display is what the checklist shows.
    mapfile -t display < <(jq -r --arg id "$id" --arg home "$HOME" '
      def human: if . >= 1073741824 then "\(. / 1073741824 * 10 | floor / 10) GiB"
        elif . >= 1048576 then "\(. / 1048576 * 10 | floor / 10) MiB"
        else "\(. / 1024 | floor) KiB" end;
      .categories[] | select(.id == $id) | .items[]
      | "\(.label // (.path | sub("^" + $home; "~")))  (\(.bytes | human))\u001f\(.path)"' <<<"$scan")
    local labels=() ticked='' line
    for line in "${display[@]}"; do labels+=("${line%%$'\x1f'*}"); done
    if jq -e --arg id "$id" '.categories[] | select(.id == $id) | .reviewSelected' <<<"$scan" >/dev/null; then
      ticked=$(
        IFS=,
        echo "${labels[*]}"
      )
    fi
    chosen=$(gum choose --no-limit --header "$(jq -r --arg id "$id" '.categories[] | select(.id == $id) | .label' <<<"$scan"): which ones?" \
      --selected="$ticked" "${labels[@]}") || exit "$EXIT_CANCELLED"
    paths=''
    for line in "${display[@]}"; do
      grep -qxF -- "${line%%$'\x1f'*}" <<<"$chosen" && paths+=${line#*$'\x1f'}$'\n'
    done
    if [[ -n $paths ]]; then
      # shellcheck disable=SC2004 # associative, declared in lib/scan.sh
      SELECTION[$id]=$paths
      keep+=("$id")
    fi
  done
  ids=("${keep[@]}")
}

background_rescan() {
  [[ ${MOLARCHY_NO_RESCAN:-0} == 1 ]] && return 0
  dry_run && return 0
  (DRY_RUN=0 ASSUME_YES=0 MOLARCHY_JSON=0 "$SELF" scan --quiet >/dev/null 2>&1 9>&- &)
}

cmd_clean() {
  local only='' except='' verbose=0
  while (($#)); do
    case $1 in
      --only)
        only=${2:?--only needs ids}
        shift
        ;;
      --only=*) only=${1#*=} ;;
      --except)
        except=${2:?--except needs ids}
        shift
        ;;
      --except=*) except=${1#*=} ;;
      -v | --verbose) verbose=1 ;;
      --list)
        local f
        while IFS= read -r f; do
          printf '%-18s %s\n' "$(basename "$f" .sh)" "$(sed -n 's/^CATEGORY_LABEL="\(.*\)"$/\1/p' "$f")"
        done < <(category_files)
        return 0
        ;;
      --whitelist)
        shift
        whitelist_cmd "$@"
        return
        ;;
      -h | --help)
        clean_usage
        return 0
        ;;
      *) die "$EXIT_USAGE" "clean: unknown option '$1'" ;;
    esac
    shift
  done

  whitelist_load
  acquire_lock

  local ids scan selection
  selection=$(select_categories "$only" "$except")
  mapfile -t ids <<<"$selection"
  [[ -n $selection ]] || die "$EXIT_USAGE" "no categories selected"
  scan=$(scan_selected "${ids[@]}")
  # A filtered scan is not the whole picture, so don't hand it to the plugin.
  [[ -n $only || -n $except ]] || write_scan_cache "$scan"

  [[ ${MOLARCHY_JSON:-0} == 1 ]] || render_table "$scan" "$verbose"

  local -a ready labels ticked
  mapfile -t ready < <(jq -r '.categories[] | select(.status == "ok") | .id' <<<"$scan")
  if ((${#ready[@]} == 0)); then
    say "" && say "Nothing to clean."
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$scan"
    return 0
  fi

  if dry_run || { ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; }; then
    if ! dry_run; then
      [[ -t 0 && -t 1 ]] || warn "not a terminal: nothing was cleaned (pass --yes to clean)"
    fi
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$scan"
    return 0
  fi

  local picked=()
  if [[ ${ASSUME_YES:-0} == 1 ]]; then
    if [[ -n $only ]]; then
      picked=("${ready[@]}")
    else
      mapfile -t picked < <(jq -r '.categories[] | select(.status == "ok" and .defaultSelected) | .id' <<<"$scan")
    fi
  else
    mapfile -t labels < <(jq -r '.categories[] | select(.status == "ok") | .label' <<<"$scan")
    mapfile -t ticked < <(jq -r '.categories[] | select(.status == "ok" and .defaultSelected) | .label' <<<"$scan")
    local chosen
    say ""
    chosen=$(gum choose --no-limit --header "Clean which?" \
      --selected="$(
        IFS=,
        echo "${ticked[*]}"
      )" "${labels[@]}") || exit "$EXIT_CANCELLED"
    mapfile -t picked < <(jq -r --arg chosen "$chosen" '
      ($chosen | split("\n")) as $c | .categories[] | select(.label as $l | $c | index($l)) | .id' <<<"$scan")
  fi
  ((${#picked[@]})) || {
    say "Nothing selected."
    return 0
  }

  review_items "$scan" picked

  local -a rooted
  mapfile -t rooted < <(jq -r --args '.categories[] | select(.needsRoot and (.id as $i | $ARGS.positional | index($i))) | .id' \
    "${picked[@]}" <<<"$scan")
  if ((${#rooted[@]})) && ! dry_run; then
    if [[ ${MOLARCHY_JSON:-0} != 1 ]]; then
      say ""
      say "${C_DIM}System categories need root: ${rooted[*]}${C_RESET}"
    fi
    if ! sudo -v; then
      warn "no root: skipping ${rooted[*]}"
      mapfile -t picked < <(printf '%s\n' "${picked[@]}" | grep -vxF -f <(printf '%s\n' "${rooted[@]}"))
      ((${#picked[@]})) || exit "$EXIT_NO_ROOT"
    fi
  fi

  say ""
  local before after results freed
  before=$(disk_free)
  results=$(run_categories clean "${picked[@]}")
  after=$(disk_free)
  freed=$(jq '[.[].bytesFreed // 0] | add // 0' <<<"$results")

  release_lock
  background_rescan

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    scan_envelope clean "$results" \
      "$(jq -nc --argjson b "$before" --argjson a "$after" --argjson f "$freed" \
        '{diskFreeBefore: $b, diskFreeAfter: $a, freedBytes: $f}')"
  else
    say ""
    say "  ${C_GREEN}${C_BOLD}Freed $(human "$freed")${C_RESET}"
  fi

  jq -e 'all(.[]; .result == "cleaned")' <<<"$results" >/dev/null || return "$EXIT_PARTIAL"
}
