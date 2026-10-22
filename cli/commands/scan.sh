# shellcheck shell=bash
# molarchy scan (SPEC §9.2): scan everything, refresh scan.json, never clean.

# shellcheck source=clean.sh
source "$COMMANDS_DIR/clean.sh"

cmd_scan() {
  local verbose=0
  while (($#)); do
    case $1 in
      -v | --verbose) verbose=1 ;;
      -h | --help)
        echo "Usage: molarchy scan [--json] [--quiet] [--verbose]"
        return 0
        ;;
      *) die "$EXIT_USAGE" "scan: unknown option '$1'" ;;
    esac
    shift
  done

  whitelist_load
  acquire_lock

  local ids scan selection
  selection=$(select_categories '' '')
  mapfile -t ids <<<"$selection"
  scan=$(scan_selected "${ids[@]}")
  write_scan_cache "$scan"

  if [[ ${MOLARCHY_JSON:-0} == 1 ]]; then
    printf '%s\n' "$scan"
  else
    render_table "$scan" "$verbose"
  fi
}
