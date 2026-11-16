# shellcheck shell=bash
# molarchy uninstall (SPEC §9.5): remove an app, then the config, data, cache
# and launchers it leaves behind. Leftovers are found before the package goes
# (pacman can no longer say what it owned afterwards) and removed only once it
# is really gone.

US=$'\x1f'
APPLICATIONS_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/applications
USER_ICON_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps

uninstall_usage() {
  cat <<'EOF'
Usage: molarchy uninstall [<app>...] [-n] [-y] [--with-data] [--permanent]
       molarchy uninstall --list [--json]

Removes a pacman package, flatpak app or Omarchy web app/TUI, then offers what
it left behind. Caches and launchers are ticked; config and data only with
--with-data. Leftovers go to the Trash unless --permanent is given. Mentions of
the app in your shell and Hyprland config are listed, never edited.
With no app, pick one from a list.
EOF
}

# --- inventory ------------------------------------------------------------------

# iec_bytes: awk filter, "12.34 MiB" in column 2 of tab-separated input -> bytes.
iec_bytes() {
  awk -F'\t' -v OFS='\t' '{
    split($2, s, " "); m = 1
    if (s[2] ~ /^K/) m = 1024; else if (s[2] ~ /^M/) m = 1024 ^ 2
    else if (s[2] ~ /^G/) m = 1024 ^ 3; else if (s[2] ~ /^T/) m = 1024 ^ 4
    printf "%s\t%d\n", $1, s[1] * m
  }'
}

# webapp_kind <desktop-file>: prints webapp or tui for launchers that
# omarchy-webapp-install / omarchy-tui-install created.
webapp_kind() {
  # shellcheck disable=SC2016 # the TUI pattern matches a literal $TERMINAL
  if grep -qE '^Exec=.*(omarchy-launch-webapp|omarchy-webapp-handler)' "$1" 2>/dev/null; then
    echo webapp
  elif grep -qE '^Exec=.*(\$TERMINAL|xdg-terminal-exec).* -e ' "$1" 2>/dev/null; then
    echo tui
  else
    return 1
  fi
}

# uninstall_apps: "<source>\x1f<id>\x1f<name>\x1f<bytes>" for everything that
# can be picked. Pacman lists explicitly installed packages; dependencies are
# still accepted by name.
uninstall_apps() {
  local name bytes id size f kind
  if has pacman; then
    while IFS=$'\t' read -r name bytes; do
      printf '%s\n' "pacman$US$name$US$name$US$bytes"
    done < <(pacman -Qei 2>/dev/null |
      awk -F': ' '/^Name/ { n = $2 } /^Installed Size/ { print n "\t" $2 }' | iec_bytes)
  fi
  if has flatpak; then
    while IFS=$'\t' read -r id name size; do
      [[ -n $id ]] || continue
      bytes=$(parse_si_size "${size// /}" 2>/dev/null || echo 0)
      printf '%s\n' "flatpak$US$id$US${name:-$id}$US$bytes"
    done < <(flatpak list --app --columns=application,name,size 2>/dev/null)
  fi
  for f in "$APPLICATIONS_DIR"/*.desktop; do
    kind=$(webapp_kind "$f") || continue
    name=${f##*/}
    printf '%s\n' "$kind$US${name%.desktop}$US${name%.desktop}$US$(bytes_of "$f")"
  done
}

# resolve_app <query>: the inventory record for a name, id or desktop id.
resolve_app() {
  local query=$1 q=${1,,} source id name bytes owner
  # A dependency is not in the picker list but can still be named.
  if has pacman && pacman -Qq -- "$query" >/dev/null 2>&1; then
    bytes=$(pacman -Qi -- "$query" 2>/dev/null |
      awk -F': ' '/^Name/ { n = $2 } /^Installed Size/ { print n "\t" $2 }' | iec_bytes | cut -f2)
    printf '%s\n' "pacman$US$query$US$query$US${bytes:-0}"
    return 0
  fi
  while IFS=$US read -r source id name bytes; do
    if [[ ${id,,} == "$q" || ${name,,} == "$q" || ($source == flatpak && ${id##*.} == "$q") ]]; then
      printf '%s\n' "$source$US$id$US$name$US$bytes"
      return 0
    fi
  done < <(uninstall_apps | grep -v "^pacman$US")
  # A desktop id: uninstall the package that ships it.
  if has pacman && owner=$(pacman -Qoq -- "/usr/share/applications/$query.desktop" 2>/dev/null); then
    resolve_app "$owner"
    return
  fi
  return 1
}

# --- signals and leftovers ------------------------------------------------------

# name_forms <name>: the name folded the way the leftovers category folds it
# (lower case, no leading dot, no -bin/-git suffix) and, for reverse-DNS ids,
# its last part as well. Sets FORMS; no subshells, since it runs per folder.
name_forms() {
  local s=${1,,}
  s=${s#.}
  [[ $s =~ ^(.*)-(bin|git|appimage|desktop|nightly|beta)$ ]] && s=${BASH_REMATCH[1]}
  FORMS=()
  [[ -n $s ]] || return 0
  FORMS=("$s")
  [[ $s == *.*.* ]] && FORMS+=("${s##*.}")
  return 0
}

# fold_names: the same folding as a filter, one name per line in and out.
fold_names() {
  awk '{
    s = tolower($0); sub(/^\./, "", s); sub(/-(bin|git|appimage|desktop|nightly|beta)$/, "", s)
    if (s == "") next
    print s
    n = split(s, p, "."); if (n >= 3) print p[n]
  }'
}

# app_binaries <source> <id>: commands this app puts on PATH.
app_binaries() {
  [[ $1 == pacman ]] || return 0
  pacman -Qlq -- "$2" 2>/dev/null | sed -n 's|^/usr/bin/\(..*\)|\1|p'
}

# app_signals <source> <id>: every name that points at this app's files.
app_signals() {
  local source=$1 id=$2 f
  # A web app or TUI is only its launcher, which remove_app already handles.
  [[ $source == pacman || $source == flatpak ]] || return 0
  {
    printf '%s\n' "$id"
    if [[ $source == pacman ]]; then
      app_binaries pacman "$id"
      while IFS= read -r f; do
        basename "$f" .desktop
        sed -n 's/^StartupWMClass=//p' "$f" 2>/dev/null
      done < <(pacman -Qlq -- "$id" 2>/dev/null | grep '^/usr/share/applications/.*\.desktop$')
    fi
  } | fold_names | awk 'length($0) >= 2 && !seen[$0]++'
}

# other_signals <id> <own-binaries>: names that belong to something else that
# stays installed. A folder matching one of these is not ours to take.
other_signals() {
  local id=$1 own=$2
  {
    has pacman && pacman -Qq 2>/dev/null
    has flatpak && flatpak list --app --columns=application 2>/dev/null
    [[ -d /usr/bin ]] && find /usr/bin -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null |
      grep -vxF -f <(printf '%s\n' "$own" "")
  } | grep -vxF -- "$id" | fold_names | sort -u
}

keep_listed() {
  local base=${1,,} pattern
  while IFS= read -r pattern; do
    # shellcheck disable=SC2053 # glob match on purpose
    [[ $base == ${pattern,,} ]] && return 0
  done < <(grep -v '^[[:space:]]*\(#\|$\)' "$LIB_DIR/leftovers-keep.txt")
  return 1
}

# app_leftovers <source> <id> <signals>: "<kind>\x1f<bytes>\x1f<path>" lines.
app_leftovers() {
  local source=$1 id=$2 root kind path base name
  local config=${XDG_CONFIG_HOME:-$HOME/.config} data=${XDG_DATA_HOME:-$HOME/.local/share}
  local cache=${XDG_CACHE_HOME:-$HOME/.cache} state=${XDG_STATE_HOME:-$HOME/.local/state}
  local -A mine=() theirs=()
  [[ -n $3 ]] || return 0
  while IFS= read -r name; do mine[$name]=1; done <<<"$3"
  while IFS= read -r name; do
    [[ -n $name ]] && theirs[$name]=1
  done < <(other_signals "$id" "$(app_binaries "$source" "$id")")
  name_forms "$id"
  local id_form=${FORMS[0]:-}

  # belongs <name>: a form of the name is one of the app's signals and none
  # is the name of something still installed.
  belongs() {
    local form hit=1
    name_forms "$1"
    for form in "${FORMS[@]}"; do
      [[ -n ${theirs[$form]:-} ]] && return 1
      [[ -n ${mine[$form]:-} ]] && hit=0
    done
    return $hit
  }

  for root in "$config" "$data" "$state" "$cache"; do
    [[ -d $root ]] || continue
    kind=config
    [[ $root == "$data" || $root == "$state" ]] && kind=data
    [[ $root == "$cache" ]] && kind=cache
    while IFS= read -r -d '' path; do
      base=${path##*/}
      [[ -L $path || $path == "$APPLICATIONS_DIR" ]] && continue
      belongs "$base" || continue
      # Shared names (fontconfig, git, systemd...) count only as the app itself.
      [[ ${FORMS[0]} != "$id_form" ]] && keep_listed "$base" && continue
      whitelist_protects "$path" && continue
      printf '%s\n' "$kind$US$(bytes_of "$path")$US$path"
    done < <(find -P "$root" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
  done

  if [[ $source == flatpak && -d $HOME/.var/app/$id ]] && ! whitelist_protects "$HOME/.var/app/$id"; then
    printf '%s\n' "data$US$(bytes_of "$HOME/.var/app/$id")$US$HOME/.var/app/$id"
  fi

  for path in "$config"/autostart/*.desktop "$APPLICATIONS_DIR"/*.desktop; do
    base=${path##*/}
    belongs "${base%.desktop}" || continue
    whitelist_protects "$path" && continue
    printf '%s\n' "launcher$US$(bytes_of "$path")$US$path"
  done
  unset -f belongs
}

# app_references <binaries>: "file:line" where shell or Hyprland config
# mentions one of the app's commands. Reported, never edited.
app_references() {
  local bins=$1 files=() f
  bins=$(awk 'length($0) >= 3' <<<"$bins")
  [[ -n $bins ]] || return 0
  for f in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
    [[ -f $f ]] && files+=("$f")
  done
  while IFS= read -r -d '' f; do files+=("$f"); done < <(
    find -P "${XDG_CONFIG_HOME:-$HOME/.config}/fish" -name '*.fish' -type f -print0 2>/dev/null
    find -P "${XDG_CONFIG_HOME:-$HOME/.config}/hypr" -name '*.conf' -type f -print0 2>/dev/null
  )
  ((${#files[@]})) || return 0
  { grep -HnwF -f <(printf '%s\n' "$bins") -- "${files[@]}" 2>/dev/null || true; } | cut -d: -f1,2
}

# --- removal --------------------------------------------------------------------

# remove_app <source> <id>: uninstall the app itself.
remove_app() {
  local source=$1 id=$2 icon
  case $source in
    pacman) run_tool pacman sudo pacman -Rns --noconfirm -- "$id" ;;
    flatpak) run_tool flatpak flatpak uninstall -y --noninteractive "$id" ;;
    webapp | tui)
      if has "omarchy-$source-remove"; then
        OMARCHY_REMOVE_NOTIFY=false run_tool "$source" "omarchy-$source-remove" "$id"
      else
        icon=$(tr '[:upper:]' '[:lower:]' <<<"$id" | sed 's/[^[:alnum:]]\+/-/g; s/^-//; s/-$//')
        safe_remove "$APPLICATIONS_DIR/$id.desktop" && safe_remove "$USER_ICON_DIR/$icon.png"
      fi
      ;;
  esac
}

# also_removed <pkg>: the other packages pacman -Rns would take along. Fails,
# printing who needs the package, when pacman would refuse to remove it.
also_removed() {
  local out
  if ! out=$(pacman -Rsp --print-format '%n' -- "$1" 2>&1); then
    sed -n 's/.* required by \(.*\)$/\1/p' <<<"$out" | sort -u | paste -sd, - | sed 's/,/, /g'
    return 1
  fi
  { grep -vxF -- "$1" <<<"$out" || true; } | paste -sd' ' -
}

cmd_uninstall() {
  local with_data=0 permanent=0 list=0 queries=()
  while (($#)); do
    case $1 in
      --with-data) with_data=1 ;;
      --permanent) permanent=1 ;;
      --list) list=1 ;;
      -h | --help)
        uninstall_usage
        return 0
        ;;
      -*) die "$EXIT_USAGE" "uninstall: unknown option '$1'" ;;
      *) queries+=("$1") ;;
    esac
    shift
  done

  if ((list)); then
    if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
      uninstall_apps | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\u001f")
        | {id: .[1], name: .[2], source: .[0], sizeBytes: (.[3] | tonumber)})'
    else
      uninstall_apps | sort -t"$US" -k3,3 -f | while IFS=$US read -r source id name bytes; do
        printf '%-8s %10s  %s\n' "$source" "$(human "$bytes")" "$name"
      done
    fi
    return 0
  fi

  whitelist_load
  acquire_lock

  local record source id name bytes
  local -a apps=()
  if ((${#queries[@]} == 0)); then
    interactive || die "$EXIT_USAGE" "uninstall: name an app (see: molarchy uninstall --list)"
    local inventory picked
    inventory=$(uninstall_apps | sort -t"$US" -k3,3 -f)
    picked=$(while IFS=$US read -r source id name bytes; do
      printf '%s  (%s, %s)\n' "$id" "$source" "$(human "$bytes")"
    done <<<"$inventory" | gum filter --placeholder "Uninstall which app?") || exit "$EXIT_CANCELLED"
    [[ -n $picked ]] || exit "$EXIT_CANCELLED"
    source=${picked##*  (}
    apps+=("$(grep -m1 -F -- "${source%%,*}$US${picked%  (*}$US" <<<"$inventory")")
  else
    local query
    for query in "${queries[@]}"; do
      record=$(resolve_app "$query") ||
        die "$EXIT_USAGE" "uninstall: nothing installed matches '$query' (see: molarchy uninstall --list)"
      apps+=("$record")
    done
  fi

  # Plan every app before touching anything.
  local signals bins extra kind path selected line reports=()
  local -a left_display=() left_paths=() left_ticked=() left_app=()
  for record in "${apps[@]}"; do
    IFS=$US read -r source id name bytes <<<"$record"
    signals=$(app_signals "$source" "$id")
    bins=$(app_binaries "$source" "$id")
    extra=''
    if [[ $source == pacman ]] && ! extra=$(also_removed "$id"); then
      die "$EXIT_ERROR" "cannot uninstall $id: ${extra:+it is required by }${extra:-pacman refuses to remove it}"
    fi

    say ""
    say "  ${C_BLUE}${C_BOLD}$name${C_RESET}  ${C_DIM}$source, $(human "$bytes")${C_RESET}"
    [[ -n $extra ]] && say "  ${C_DIM}also removes: $extra${C_RESET}"

    local left='' refs
    while IFS=$US read -r kind bytes path; do
      [[ -n $path ]] || continue
      selected=false
      [[ $kind == cache || $kind == launcher || $with_data == 1 ]] && selected=true
      line=$(printf '%-8s %10s  %s' "$kind" "$(human "$bytes")" "${path/#$HOME/\~}")
      left_display+=("$line")
      left_paths+=("$path")
      left_app+=("$id")
      [[ $selected == true ]] && left_ticked+=("$line")
      say "    $line$([[ $selected == true ]] || echo "  ${C_DIM}(kept)${C_RESET}")"
      left+=$(jq -nc --arg path "$path" --arg kind "$kind" --argjson bytes "$bytes" --argjson selected "$selected" \
        '{path: $path, kind: $kind, bytes: $bytes, selected: $selected}')$'\n'
    done < <(app_leftovers "$source" "$id" "$signals")

    refs=$(app_references "$bins")
    if [[ -n $refs ]]; then
      say "  ${C_YELLOW}still mentioned in:${C_RESET}"
      while IFS= read -r line; do say "    ${line/#$HOME/\~}"; done <<<"$refs"
    fi

    reports+=("$(jq -sc --arg id "$id" --arg name "$name" --arg source "$source" \
      --arg extra "$extra" --arg refs "$refs" \
      '{id: $id, name: $name, source: $source,
        alsoRemoves: ($extra | split(" ") | map(select(length > 0))),
        leftovers: ., references: ($refs | split("\n") | map(select(length > 0)))}' <<<"$left")")
  done

  local report
  report=$(printf '%s\n' "${reports[@]}" | jq -sc '{schema: 1, mode: "uninstall", apps: .}')

  if dry_run || { ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; }; then
    dry_run || [[ -t 0 && -t 1 ]] || warn "not a terminal: nothing was uninstalled (pass --yes)"
    [[ ${MOLARCHY_JSON:-0} == 1 ]] && printf '%s\n' "$report"
    return 0
  fi

  local chosen=("${left_ticked[@]}")
  if [[ ${ASSUME_YES:-0} != 1 ]]; then
    say ""
    if ((${#left_display[@]})); then
      local picked_left
      picked_left=$(pick_many "Also remove which leftovers? They go $( ((permanent)) && echo "for good" || echo "to the Trash")." "$(printf '%s\n' "${left_ticked[@]}")" "${left_display[@]}") || exit "$EXIT_CANCELLED"
      mapfile -t chosen <<<"$picked_left"
    fi
    gum confirm "Uninstall $(printf '%s\n' "${apps[@]}" | cut -d"$US" -f3 | paste -sd, - | sed 's/,/, /g')?" ||
      exit "$EXIT_CANCELLED"
  fi

  local i failed=0 freed=0 removed=() results='{}'
  for record in "${apps[@]}"; do
    IFS=$US read -r source id name bytes <<<"$record"
    if ! remove_app "$source" "$id"; then
      # The app is still there, so its files are not leftovers.
      failed=$((failed + 1))
      results=$(jq -c --arg id "$id" '.[$id] = "failed"' <<<"$results")
      say "  ${C_RED}✗${C_RESET} $name ${C_DIM}not removed; its files were left alone${C_RESET}"
      continue
    fi
    results=$(jq -c --arg id "$id" '.[$id] = "removed"' <<<"$results")
    say "  ${C_GREEN}✓${C_RESET} $name"
    for i in "${!left_display[@]}"; do
      [[ ${left_app[$i]} == "$id" ]] || continue
      printf '%s\n' "${chosen[@]}" | grep -qxF -- "${left_display[$i]}" || continue
      bytes=$(bytes_of "${left_paths[$i]}")
      if { ((permanent)) && safe_remove "${left_paths[$i]}"; } ||
        { ! ((permanent)) && safe_trash "${left_paths[$i]}"; }; then
        freed=$((freed + bytes))
        removed+=("${left_paths[$i]}")
      else
        failed=$((failed + 1))
      fi
    done
  done

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    jq -c --argjson results "$results" --argjson freed "$freed" --args \
      '.apps |= map(. + {result: $results[.id]}) | . + {freedBytes: $freed, removed: $ARGS.positional}' \
      "${removed[@]}" <<<"$report"
  elif ((${#removed[@]})); then
    say ""
    say "  ${C_GREEN}${C_BOLD}$( ((permanent)) && echo Deleted || echo Trashed) ${#removed[@]} leftovers, $(human "$freed")${C_RESET}"
  fi
  ((failed == 0)) || return "$EXIT_PARTIAL"
}
