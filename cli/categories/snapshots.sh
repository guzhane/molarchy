# shellcheck shell=bash
# Btrfs snapshots taken by snapper's "number" cleanup (Omarchy snapshots
# before every update). Listing them needs root, so the scan reads snapper's
# config instead: if it may hold more snapshots than snapshot_keep, there is
# probably something to prune, but its size is unknown. Unticked by default.

CATEGORY_ID=snapshots
CATEGORY_LABEL="Snapshots"
CATEGORY_GROUP=system
CATEGORY_ROOT=1
CATEGORY_DEFAULT_SELECTED=0
CATEGORY_ORDER=60

snapper_configs() {
  local file=${MOLARCHY_SNAPPER_CONF:-/etc/conf.d/snapper}
  [[ -r $file ]] || return 0
  # SNAPPER_CONFIGS="root home": one name per line.
  sed -n 's/^SNAPPER_CONFIGS="\(.*\)"/\1/p' "$file" | tr -s ' ' '\n'
}

# number_limit <config>: upper bound of NUMBER_LIMIT ("5" or "2-10").
number_limit() {
  local file=${MOLARCHY_SNAPPER_CONFIG_DIR:-/etc/snapper/configs}/$1
  sed -n 's/^NUMBER_LIMIT="\(.*\)"/\1/p' "$file" 2>/dev/null | sed 's/.*-//'
}

category_detect() {
  if ! has snapper; then
    REASON="snapper not installed"
    return 1
  fi
  [[ -n $(snapper_configs) ]] && return 0
  REASON="no snapper configs"
  return 1
}

category_scan() {
  local keep config limit configs=()
  keep=$(cfg snapshot_keep)
  while IFS= read -r config; do
    [[ -n $config ]] || continue
    limit=$(number_limit "$config")
    if [[ -z $limit || $limit -gt $keep ]]; then
      ITEMS+=("0"$'\t'"snapper:$config"$'\t'"$config")
      configs+=("$config")
    fi
  done < <(snapper_configs)
  ((${#configs[@]})) || return 0
  UNSIZED=1
  NOTE="size unknown; keeps $keep"
}

category_clean() {
  local config rc=0
  while IFS= read -r config; do
    root_run snapshots-prune "${config#snapper:}" "$(cfg snapshot_keep)" || rc=1
  done < <(item_paths)
  return $rc
}
