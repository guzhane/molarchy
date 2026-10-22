#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  unset MOLARCHY_JOURNAL_MAX MOLARCHY_PURGE_IDLE_DAYS MOLARCHY_COLOR
  load_libs
  mkdir -p "$CONFIG_DIR"
}

@test "defaults apply without a config file" {
  config_load
  [ "$(cfg journal_max)" = 200M ]
  [ "$(cfg purge_idle_days)" = 7 ]
}

@test "file values are read, with comments and blank lines" {
  printf '# comment\n\njournal_max = 1G\n  purge_idle_days=3  \n' >"$CONFIG_FILE"
  config_load
  [ "$(cfg journal_max)" = 1G ]
  [ "$(cfg purge_idle_days)" = 3 ]
}

@test "environment overrides the file" {
  echo 'journal_max = 1G' >"$CONFIG_FILE"
  export MOLARCHY_JOURNAL_MAX=50M
  config_load
  [ "$(cfg journal_max)" = 50M ]
}

@test "an invalid value exits 2 and names the key" {
  echo 'purge_idle_days = soon' >"$CONFIG_FILE"
  run config_load
  [ "$status" -eq 2 ]
  [[ $output == *purge_idle_days* ]]
}

@test "a malformed line exits 2 with its line number" {
  printf 'journal_max = 1G\nthis is not config\n' >"$CONFIG_FILE"
  run config_load
  [ "$status" -eq 2 ]
  [[ $output == *":2:"* ]]
}

@test "unknown keys warn but do not fail" {
  echo 'frobnicate = yes' >"$CONFIG_FILE"
  run config_load
  [ "$status" -eq 0 ]
  [[ $output == *"unknown key 'frobnicate'"* ]]
}

@test "the config file is never executed" {
  echo 'journal_max = $(touch '"$HOME"'/pwned)' >"$CONFIG_FILE"
  run config_load
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/pwned" ]
}
