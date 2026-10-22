# shellcheck shell=bash
# molarchy installer (SPEC §9.4): leftover installer files in Downloads.

installer_usage() {
  cat <<'EOF'
Usage: molarchy installer [-n] [-y] [--json]

Finds ISOs, disk images, AppImages, packages and installer archives in
~/Downloads and ~/Desktop older than installer_age_days (default 14). Files
older than 30 days are ticked. Deletion is permanent.
EOF
}

installer_dirs() {
  local dir dirs=("$HOME/Downloads" "$HOME/Desktop")
  local user_dirs=${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs
  if [[ -r $user_dirs ]]; then
    dir=$(sed -n 's/^XDG_DOWNLOAD_DIR="\(.*\)"/\1/p' "$user_dirs")
    dir=${dir/\$HOME/$HOME}
    [[ -n $dir ]] && dirs+=("$dir")
  fi
  for dir in "${dirs[@]}"; do
    [[ -d $dir ]] && realpath -- "$dir"
  done | sort -u
}

# installer_files <dir> <min_age_days>: "<bytes>\x1f<age_days>\x1f<path>"
installer_files() {
  local now
  now=$(date +%s)
  find "$1" -maxdepth 2 -type f -mtime +"$2" \( \
    -iname '*.iso' -o -iname '*.AppImage' -o -iname '*.pkg.tar.zst' -o -iname '*.pkg.tar.xz' \
    -o -iname '*.deb' -o -iname '*.rpm' -o -iname '*.flatpakref' -o -iname '*.flatpak' -o -iname '*.run' \
    -o \( -iname '*.img' -size +100M \) \
    -o \( \( -iname '*.zip' -o -iname '*.tar.*' -o -iname '*.tgz' \) \
    \( -iname '*setup*' -o -iname '*install*' -o -iname '*linux-x64*' -o -iname '*linux-amd64*' -o -iname '*linux64*' \) \) \
    \) -printf '%b\037%T@\037%p\n' 2>/dev/null |
    awk -F'\x1f' -v now="$now" '{ printf "%d\x1f%d\x1f%s\n", $1 * 512, (now - $2) / 86400, $3 }'
}

cmd_installer() {
  while (($#)); do
    case $1 in
      -h | --help)
        installer_usage
        return 0
        ;;
      *) die "$EXIT_USAGE" "installer: unknown option '$1'" ;;
    esac
  done

  whitelist_load
  acquire_lock

  local age dir line bytes days path
  age=$(cfg installer_age_days)
  local -a display=() paths=() ticked=() records=()
  while IFS= read -r dir; do
    while IFS=$'\x1f' read -r bytes days path; do
      whitelist_protects "$path" && continue
      line=$(printf '%10s  %4sd  %s' "$(human "$bytes")" "$days" "${path/#$HOME/\~}")
      display+=("$line")
      paths+=("$path")
      ((days >= 30)) && ticked+=("$line")
      records+=("$(jq -nc --arg path "$path" --argjson bytes "$bytes" --argjson days "$days" \
        '{path: $path, bytes: $bytes, ageDays: $days, selected: ($days >= 30)}')")
    done < <(installer_files "$dir" "$age")
  done < <(installer_dirs)

  local report
  report=$(printf '%s\n' "${records[@]}" | jq -sc 'map(select(. != null)) |
    {schema: 1, mode: "installer", totalBytes: (map(.bytes) | add // 0), files: .}')

  if ((${#display[@]} == 0)); then
    say "No leftover installers older than $age days."
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$report"
    return 0
  fi

  if [[ ${MOLARCHY_JSON:-0} != 1 ]]; then
    say ""
    say "  ${C_BLUE}${C_BOLD}$(printf '%10s  %5s  %s' Size Age File)${C_RESET}"
    printf '  %s\n' "${display[@]}"
    say ""
    say "  ${C_BOLD}$(human "$(jq .totalBytes <<<"$report")")${C_RESET} in ${#display[@]} files"
  fi

  if dry_run || { ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; }; then
    dry_run || [[ -t 0 && -t 1 ]] || warn "not a terminal: nothing was deleted (pass --yes)"
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$report"
    return 0
  fi

  local chosen=()
  if [[ ${ASSUME_YES:-0} == 1 ]]; then
    chosen=("${ticked[@]}")
  else
    local picked
    say ""
    picked=$(gum choose --no-limit --header "Delete which? (30+ days are ticked)" \
      --selected="$(
        IFS=,
        echo "${ticked[*]}"
      )" "${display[@]}") || exit "$EXIT_CANCELLED"
    mapfile -t chosen <<<"$picked"
  fi

  local i freed=0 failed=0 removed=()
  for i in "${!display[@]}"; do
    printf '%s\n' "${chosen[@]}" | grep -qxF -- "${display[$i]}" || continue
    bytes=$(bytes_of "${paths[$i]}")
    if safe_remove "${paths[$i]}"; then
      freed=$((freed + bytes))
      removed+=("${paths[$i]}")
    else
      failed=$((failed + 1))
    fi
  done

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    jq -c --argjson freed "$freed" --args '. + {freedBytes: $freed, removed: $ARGS.positional}' \
      "${removed[@]}" <<<"$report"
  else
    say ""
    say "  ${C_GREEN}${C_BOLD}Deleted ${#removed[@]} files, freed $(human "$freed")${C_RESET}"
  fi
  ((failed == 0)) || return "$EXIT_PARTIAL"
}
