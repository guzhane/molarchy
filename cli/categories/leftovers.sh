# shellcheck shell=bash
# Config, data and cache folders of apps that are no longer installed
# (SPEC §7.6). Heuristic by nature, so: unticked by default, reviewed folder
# by folder, untouched for leftover_age_days, and moved to Trash, not deleted.

CATEGORY_ID=leftovers
CATEGORY_LABEL="App leftovers"
CATEGORY_GROUP=desktop
CATEGORY_DEFAULT_SELECTED=0
CATEGORY_REVIEW=1
CATEGORY_REVIEW_SELECTED=0
CATEGORY_ORDER=140

leftover_roots() {
  printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}" "${XDG_DATA_HOME:-$HOME/.local/share}" \
    "${XDG_CACHE_HOME:-$HOME/.cache}"
}

# Every name that says "this app is still here", one per line.
name_signals() {
  local dir f path_dirs
  has pacman && pacman -Qq 2>/dev/null
  # Every PATH entry counts: brew, cargo, mise shims and ~/.local/bin included.
  IFS=: read -ra path_dirs <<<"$PATH"
  for dir in "${path_dirs[@]}" /usr/local/bin "$HOME/.local/bin" /opt \
    "${XDG_DATA_HOME:-$HOME/.local/share}/mise/installs"; do
    [[ -d $dir ]] && find "$dir" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null
  done
  for dir in /usr/share/applications "${XDG_DATA_HOME:-$HOME/.local/share}/applications" \
    /var/lib/flatpak/exports/share/applications \
    "${XDG_DATA_HOME:-$HOME/.local/share}/flatpak/exports/share/applications"; do
    [[ -d $dir ]] || continue
    for f in "$dir"/*.desktop; do
      [[ -e $f ]] || continue
      f=${f##*/}
      echo "${f%.desktop}"
    done
    grep -h '^StartupWMClass=' "$dir"/*.desktop 2>/dev/null | cut -d= -f2-
  done
  has flatpak && flatpak list --app --columns=application 2>/dev/null
  return 0
}

keep_patterns() {
  local file=$LIB_DIR/leftovers-keep.txt
  grep -v '^[[:space:]]*\(#\|$\)' "$file"
}

category_detect() { return 0; }

category_scan() {
  local days root name path
  local -a candidates=()
  days=$(cfg leftover_age_days)

  # awk decides which names match nothing installed; bash does the file checks.
  while IFS= read -r root; do
    [[ -d $root ]] || continue
    while IFS= read -r name; do
      candidates+=("$root/$name")
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null |
      awk -v signals=<(name_signals) -v keeps=<(keep_patterns) '
        function norm(s) {
          s = tolower(s); sub(/^\./, "", s)
          sub(/-(bin|git|appimage|desktop|nightly|beta)$/, "", s)
          return s
        }
        function last(s,   n, p) { n = split(s, p, "."); return n >= 3 ? p[n] : s }
        BEGIN {
          while ((getline s < signals) > 0) {
            s = norm(s); if (s == "") continue
            sig[s] = 1; sig[last(s)] = 1
            if (length(s) >= 3) long[s] = 1
          }
        }
        {
          n = norm($0); l = last(n)
          if (n in sig || l in sig) next
          for (s in long) if (index(n, s "-") == 1 || index(s, n "-") == 1) next
          print
        }')
  done < <(leftover_roots)

  local pattern keep base
  mapfile -t keeps < <(keep_patterns)
  for path in "${candidates[@]}"; do
    base=${path##*/}
    keep=0
    for pattern in "${keeps[@]}"; do
      # shellcheck disable=SC2053 # glob match on purpose
      if [[ ${base,,} == ${pattern,,} ]]; then
        keep=1
        break
      fi
    done
    ((keep)) && continue
    [[ -L $path ]] && continue
    whitelist_protects "$path" && continue
    # Anything touched recently means the app is probably still in use.
    [[ -n $(find "$path" -newermt "-$days days" -print -quit 2>/dev/null) ]] && continue
    add_item "$path"
  done
  NOTE="${#ITEMS[@]} folders, to Trash"
}

category_clean() {
  local path rc=0
  while IFS= read -r path; do
    safe_trash "$path" || rc=1
  done < <(item_paths)
  return $rc
}
