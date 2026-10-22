# shellcheck shell=bash
# Browser disk caches (SPEC §7.5). Only cache directories: profiles, cookies
# and history live elsewhere and are never touched. A browser that is running
# is skipped, and checked again right before cleaning.

CATEGORY_ID=browsers
CATEGORY_LABEL="Browser caches"
CATEGORY_GROUP=desktop
CATEGORY_ORDER=110

# name<TAB>process names (comma separated)<TAB>cache globs (space separated)
browser_table() {
  local c=${XDG_CACHE_HOME:-$HOME/.cache}
  cat <<EOF
Chromium	chromium	$c/chromium
Chrome	chrome	$c/google-chrome*
Brave	brave	$c/BraveSoftware
Vivaldi	vivaldi-bin	$c/vivaldi
Helium	helium	$c/net.imput.helium
Edge	msedge	$c/microsoft-edge*
Firefox	firefox,firefox-bin	$c/mozilla/firefox/*/cache2
Zen	zen,zen-bin	$c/zen/*/cache2
EOF
}

browser_running() {
  local name
  for name in ${1//,/ }; do
    process_running "$name" && return 0
  done
  return 1
}

category_detect() {
  local name procs globs
  while IFS=$'\t' read -r name procs globs; do
    # shellcheck disable=SC2086 # globs split on purpose
    [[ -n $(glob_paths $globs) ]] && return 0
  done < <(browser_table 2>/dev/null)
  REASON="no browser caches found"
  return 1
}

category_scan() {
  local name procs globs path running=()
  while IFS=$'\t' read -r name procs globs; do
    # shellcheck disable=SC2086
    mapfile -t paths < <(glob_paths $globs)
    ((${#paths[@]})) || continue
    if browser_running "$procs"; then
      running+=("$name")
      continue
    fi
    for path in "${paths[@]}"; do
      add_item "$path" "$name"
    done
  done < <(browser_table)
  NOTE=$(top_labels 3)
  if ((${#running[@]})); then
    local open
    open=$(
      IFS=,
      echo "${running[*]}"
    )
    NOTE="skips open: ${open//,/, }"
  fi
}

category_clean() {
  local item bytes path label rc=0
  local -A procs_of=()
  local name procs globs
  while IFS=$'\t' read -r name procs globs; do
    procs_of[$name]=$procs
  done < <(browser_table)

  for item in "${ITEMS[@]}"; do
    IFS=$'\t' read -r bytes path label <<<"$item"
    if browser_running "${procs_of[$label]}"; then
      debug "$label started since the scan; leaving $path"
      continue
    fi
    safe_remove "$path" || rc=1
  done
  return $rc
}
