# shellcheck shell=bash
# molarchy purge (SPEC §9.3): rebuildable build artifacts in project folders.

PURGE_PATHS_FILE=$CONFIG_DIR/purge_paths
PURGE_DEFAULT_ROOTS=(Projects GitHub dev Work code src)

# Artifact dir names. Some only count with a marker file next to them.
PURGE_NAMES=(node_modules target .venv venv build dist .next .nuxt .svelte-kit .turbo
  .parcel-cache .angular .gradle .dart_tool .pytest_cache .mypy_cache .ruff_cache
  zig-cache .zig-cache)

purge_usage() {
  cat <<'EOF'
Usage: molarchy purge [paths...] [-n] [-y] [--json] [--days N] [--all]
       molarchy purge --paths

Finds build artifacts (node_modules, target, .venv, dist, ...) in your projects
and lists them one line per project (the git repository, so a monorepo is one
line), idle projects first.
Inside a git repository, build, dist, target and venv folders count only when
git ignores them. Projects active in the last N days (purge_idle_days, default
7) are listed but not ticked. --yes purges the idle ones; --all includes active projects too.
--paths edits the folders to scan (default: ~/Projects ~/GitHub ~/dev ~/Work
~/code ~/src).
EOF
}

purge_roots() {
  local root
  if (($#)); then
    for root in "$@"; do realpath -e -- "$root" 2>/dev/null || warn "no such folder: $root"; done
  elif [[ -s $PURGE_PATHS_FILE ]]; then
    while IFS= read -r root; do
      [[ -z $root || $root == \#* ]] && continue
      root=${root/#\~/$HOME}
      [[ -d $root ]] && realpath -- "$root"
    done <"$PURGE_PATHS_FILE"
  else
    for root in "${PURGE_DEFAULT_ROOTS[@]}"; do
      [[ -d $HOME/$root ]] && realpath -- "$HOME/$root"
    done
  fi
  return 0
}

# artifact_valid <path>: the marker rules for ambiguous names.
artifact_valid() {
  local dir=${1%/*} name=${1##*/} m
  case $name in
    target) [[ -f $dir/Cargo.toml ]] ;;
    .venv | venv)
      [[ -f $dir/pyproject.toml || -f $dir/setup.py ]] && return 0
      for m in "$dir"/requirements*.txt; do [[ -f $m ]] && return 0; done
      return 1
      ;;
    build | dist)
      for m in package.json pyproject.toml CMakeLists.txt meson.build build.gradle build.gradle.kts; do
        [[ -f $dir/$m ]] && return 0
      done
      return 1
      ;;
    *) return 0 ;;
  esac
}

# artifact_protected <path>: prints why it must stay, if it must.
artifact_protected() {
  local path=$1 dir=${1%/*} name=${1##*/}
  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
    [[ -n $(git -C "$dir" ls-files -- "$name" 2>/dev/null | head -n1) ]]; then
    echo "contains git-tracked files"
    return 0
  fi
  # build, dist, target and venv are ordinary folder names too. In a git
  # repository an untracked one that isn't ignored is work not yet committed,
  # not build output.
  case $name in
    build | dist | target | .venv | venv)
      if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
        ! git -C "$dir" check-ignore -q -- "$name" 2>/dev/null; then
        echo "not ignored by git"
        return 0
      fi
      ;;
  esac
  if [[ -n $(find "$path" -mindepth 1 -maxdepth 3 -name .git -print -quit 2>/dev/null) ]]; then
    echo "contains a nested git repository"
    return 0
  fi
  if [[ -n $(find "$path" -maxdepth 2 -type f \( -name '*.pem' -o -name 'id_rsa*' -o -name 'id_ed25519*' -o -name '*.key' \) -print -quit 2>/dev/null) ]]; then
    echo "contains key files"
    return 0
  fi
  if whitelist_protects "$path"; then
    echo "whitelisted"
    return 0
  fi
  return 1
}

# project_of <artifact>: the git repository holding it (so a monorepo is one
# project), or else the folder it sits in.
project_of() {
  local dir=${1%/*} top
  top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) && [[ -n $top ]] && dir=$top
  printf '%s\n' "$dir"
}

# idle_days <project-dir>: days since the last commit or the newest file
# outside artifacts and .git, whichever is later.
idle_days() {
  local dir=$1 newest commit prune=() name
  for name in "${PURGE_NAMES[@]}" .git; do prune+=(-name "$name" -o); done
  newest=$(find "$dir" -maxdepth 3 \( "${prune[@]::${#prune[@]}-1}" \) -prune \
    -o -type f -printf '%T@\n' 2>/dev/null | sort -n | tail -n1)
  newest=${newest%.*}
  [[ -n $newest ]] || newest=$(stat -c %Y -- "$dir")
  commit=$(git -C "$dir" log -1 --format=%ct 2>/dev/null) || commit=0
  ((${commit:-0} > newest)) && newest=$commit
  echo $((($(date +%s) - newest) / 86400))
}

# purge_find <root>: artifact dirs, NUL separated, not descending into them.
purge_find() {
  local names=() name
  for name in "${PURGE_NAMES[@]}"; do names+=(-name "$name" -o); done
  find -P "$1" -xdev -mindepth 1 -type d \
    \( "${names[@]::${#names[@]}-1}" \) -print0 -prune \
    -o -type d -name '.*' -prune 2>/dev/null
}

cmd_purge() {
  local args=() all=0 days
  days=$(cfg purge_idle_days)
  while (($#)); do
    case $1 in
      --days)
        days=${2:?--days needs a number}
        shift
        ;;
      --days=*) days=${1#*=} ;;
      --all) all=1 ;;
      --paths)
        mkdir -p "$CONFIG_DIR"
        [[ -e $PURGE_PATHS_FILE ]] || printf '# One folder per line. Empty means the defaults.\n' >"$PURGE_PATHS_FILE"
        exec "${EDITOR:-nano}" "$PURGE_PATHS_FILE"
        ;;
      -h | --help)
        purge_usage
        return 0
        ;;
      -*) die "$EXIT_USAGE" "purge: unknown option '$1'" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  [[ $days =~ ^[0-9]+$ ]] || die "$EXIT_USAGE" "--days takes a number"

  whitelist_load
  acquire_lock

  local roots root
  mapfile -t roots < <(purge_roots "${args[@]}")
  if ((${#roots[@]} == 0)); then
    say "No project folders to scan. Pass some, or set them with: molarchy purge --paths"
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && jq -nc '{schema: 1, mode: "purge", projects: [], totalBytes: 0}'
    return 0
  fi

  [[ -t 2 && ${MOLARCHY_JSON:-0} != 1 && ${MOLARCHY_QUIET:-0} != 1 ]] &&
    printf '%sScanning %s…%s' "$C_DIM" "${roots[*]/#$HOME/\~}" "$C_RESET" >&2

  # One record per artifact: project, idle days, path, kind, bytes, selected.
  local records='' path project reason idle bytes selected
  local -A idle_of=()
  for root in "${roots[@]}"; do
    while IFS= read -r -d '' path; do
      artifact_valid "$path" || continue
      if reason=$(artifact_protected "$path"); then
        debug "keeping $path: $reason"
        continue
      fi
      project=$(project_of "$path")
      [[ -n ${idle_of[$project]+x} ]] || idle_of[$project]=$(idle_days "$project")
      idle=${idle_of[$project]}
      bytes=$(bytes_of "$path")
      ((bytes > 0)) || continue
      selected=false
      ((all || idle >= days)) && selected=true
      records+=$(jq -nc --arg project "$project" --argjson idle "$idle" --arg path "$path" \
        --arg kind "${path##*/}" --argjson bytes "$bytes" --argjson selected "$selected" \
        '{project: $project, idleDays: $idle, path: $path, kind: $kind, bytes: $bytes, selected: $selected}')$'\n'
    done < <(purge_find "$root")
  done
  [[ -t 2 && ${MOLARCHY_JSON:-0} != 1 ]] && printf '\r\e[2K' >&2

  # Idle projects first, since those are the ones on offer; biggest first
  # within each half.
  local report
  report=$(jq -sc '{schema: 1, mode: "purge",
    totalBytes: (map(.bytes) | add // 0),
    projects: (group_by(.project) | map({path: .[0].project, idleDays: .[0].idleDays,
      artifacts: (map({path, kind, bytes, selected}) | sort_by(-.bytes))})
      | sort_by([(any(.artifacts[]; .selected) | not), -(.artifacts | map(.bytes) | add)]))}' <<<"$records")

  if [[ $(jq '.projects | length' <<<"$report") == 0 ]]; then
    say "No build artifacts found."
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$report"
    return 0
  fi

  # One line per project, "<size>  <idle>  <path>  <what>": a monorepo with
  # forty node_modules is one decision, not forty.
  local -a lines=() projects=() ticked=() display=()
  mapfile -t lines < <(jq -r --arg home "$HOME" '.projects[]
    | [(.artifacts | map(.bytes) | add), .idleDays, (.path | sub("^" + $home; "~")), .path,
       any(.artifacts[]; .selected), (.artifacts | length),
       (.artifacts | group_by(.kind) | sort_by(-(map(.bytes) | add)) | map(.[0].kind) | .[:3] | join(", "))
         + (if (.artifacts | map(.kind) | unique | length) > 3 then ", …" else "" end)]
    | map(tostring) | join("\u001f")' <<<"$report")
  local line b d shown full sel count kinds artifacts=0 idle_bytes=0
  for line in "${lines[@]}"; do
    IFS=$'\x1f' read -r b d shown full sel count kinds <<<"$line"
    artifacts=$((artifacts + count))
    if ((count > 1)); then kinds="$count folders: $kinds"; fi
    line="$(printf '%10s  %4sd  %s  (%s)' "$(human "$b")" "$d" "$shown" "$kinds")"
    display+=("$line")
    projects+=("$full")
    if [[ $sel == true ]]; then
      ticked+=("$line")
      idle_bytes=$((idle_bytes + b))
    fi
  done

  if [[ ${MOLARCHY_JSON:-0} != 1 ]]; then
    local i shown_active=0
    say ""
    say "  ${C_BLUE}${C_BOLD}$(printf '%10s  %5s  %s' Size Idle Project)${C_RESET}"
    for i in "${!display[@]}"; do
      if ((i < ${#ticked[@]})); then
        say "  ${display[$i]}"
      else
        # The rest were worked on lately: listed, never ticked unless --all.
        if ((shown_active == 0 && ${#ticked[@]} > 0)); then
          say "  ${C_DIM}active in the last $days days${C_RESET}"
        fi
        shown_active=1
        say "  ${C_DIM}${display[$i]}${C_RESET}"
      fi
    done
    say ""
    say "  ${C_BOLD}$(human "$(jq .totalBytes <<<"$report")")${C_RESET} in ${#display[@]} projects ($artifacts folders); ${C_BOLD}$(human "$idle_bytes")${C_RESET} in ${#ticked[@]} idle for ${days}+ days"
  fi

  if dry_run || { ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; }; then
    dry_run || [[ -t 0 && -t 1 ]] || warn "not a terminal: nothing was purged (pass --yes to purge idle projects)"
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$report"
    return 0
  fi

  local chosen=()
  if [[ ${ASSUME_YES:-0} == 1 ]]; then
    chosen=("${ticked[@]}")
  else
    local picked
    say ""
    picked=$(pick_many "Purge which projects? Idle ${days}+ days are ticked." "$(printf '%s\n' "${ticked[@]}")" "${display[@]}") || exit "$EXIT_CANCELLED"
    mapfile -t chosen <<<"$picked"
  fi

  local i path freed=0 failed=0 done_paths=()
  for i in "${!display[@]}"; do
    printf '%s\n' "${chosen[@]}" | grep -qxF -- "${display[$i]}" || continue
    while IFS= read -r path; do
      bytes=$(bytes_of "$path")
      if safe_remove "$path"; then
        freed=$((freed + bytes))
        done_paths+=("$path")
      else
        failed=$((failed + 1))
      fi
    done < <(jq -r --arg p "${projects[$i]}" '.projects[] | select(.path == $p) | .artifacts[].path' <<<"$report")
  done

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    jq -c --argjson freed "$freed" --args '. + {freedBytes: $freed, purged: $ARGS.positional}' \
      "${done_paths[@]}" <<<"$report"
  else
    say ""
    say "  ${C_GREEN}${C_BOLD}Purged ${#done_paths[@]} folders, freed $(human "$freed")${C_RESET}"
  fi
  ((failed == 0)) || return "$EXIT_PARTIAL"
}
