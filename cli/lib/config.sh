# shellcheck shell=bash
# Config loading (SPEC §3). The file is parsed, never sourced. Each value ends
# up exported as MOLARCHY_<KEY> so category subprocesses see the same settings,
# and an environment variable of that name overrides the file.

# key -> "type default"
declare -gA CONFIG_SCHEMA=(
  [pacman_keep]="int 1"
  [pacman_uninstalled_keep]="int 0"
  [journal_max]="size 200M"
  [snapshot_keep]="posint 2"
  [tmp_age_days]="posint 10"
  [leftover_age_days]="int 30"
  [purge_idle_days]="int 7"
  [installer_age_days]="int 14"
  [exclude_categories]="list "
  [color]="color auto"
)

config_valid() {
  local type=$1 value=$2
  case $type in
    int) [[ $value =~ ^[0-9]+$ ]] ;;
    posint) [[ $value =~ ^[0-9]+$ ]] && ((value >= 1)) ;;
    size) parse_size "$value" >/dev/null ;;
    list) [[ $value =~ ^[a-z,[:space:]-]*$ ]] ;;
    color) [[ $value == auto || $value == always || $value == never ]] ;;
    *) return 1 ;;
  esac
}

config_load() {
  local -A file_values=()
  local line key value n=0

  if [[ -e $CONFIG_FILE ]]; then
    [[ -r $CONFIG_FILE ]] || die "$EXIT_USAGE" "cannot read $CONFIG_FILE"
    while IFS= read -r line || [[ -n $line ]]; do
      ((++n))
      [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
      if [[ ! $line =~ ^[[:space:]]*([a-z_]+)[[:space:]]*=[[:space:]]*(.*[^[:space:]])?[[:space:]]*$ ]]; then
        die "$EXIT_USAGE" "$CONFIG_FILE:$n: expected 'key = value'"
      fi
      key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
      if [[ -z ${CONFIG_SCHEMA[$key]:-} ]]; then
        warn "$CONFIG_FILE:$n: unknown key '$key' ignored"
        continue
      fi
      file_values[$key]=$value
    done <"$CONFIG_FILE"
  fi

  local spec type default var
  for key in "${!CONFIG_SCHEMA[@]}"; do
    spec=${CONFIG_SCHEMA[$key]}
    type=${spec%% *} default=${spec#* }
    var=MOLARCHY_${key^^}
    if [[ -n ${!var+x} ]]; then
      value=${!var}
    elif [[ -n ${file_values[$key]+x} ]]; then
      value=${file_values[$key]}
    else
      value=$default
    fi
    config_valid "$type" "$value" || die "$EXIT_USAGE" "invalid value for $key: '$value'"
    export "$var=$value"
  done
}

# cfg <key> -> value (after config_load, or from the inherited environment).
cfg() {
  local var=MOLARCHY_${1^^}
  printf '%s\n' "${!var:-}"
}
