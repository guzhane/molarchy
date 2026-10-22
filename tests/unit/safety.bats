#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  load_libs
  whitelist_load
  export MOLARCHY_NO_OPLOG=1
}

refuses() {
  run safety_check "$1"
  [ "$status" -eq 1 ]
  [[ $output == *"$2"* ]]
}

@test "refuses /, \$HOME and direct children of /" {
  refuses / "top-level"
  refuses "$HOME" "top-level"
  refuses /tmp "top-level"
}

@test "refuses system directories" {
  refuses /usr/share/foo "system directory /usr"
  refuses /etc/passwd "system directory /etc"
}

@test "refuses relative, non-normalised and multi-line paths" {
  refuses "relative/path" "absolute"
  refuses "$HOME/a/../b" "normalised"
  refuses "$HOME//a" "normalised"
  refuses "$HOME/a"$'\n'"b" "absolute"
}

@test "refuses whitelisted paths" {
  mkdir -p "$CONFIG_DIR" "$HOME/keep"
  echo '~/keep' >"$WHITELIST_FILE"
  whitelist_load
  refuses "$HOME/keep/x" "whitelisted"
}

@test "safe_remove deletes an ordinary path" {
  mkfile "$HOME/junk/a" 4
  safe_remove "$HOME/junk"
  [ ! -e "$HOME/junk" ]
}

@test "safe_remove of a symlink removes the link, never the target" {
  mkfile "$HOME/precious/data" 4
  mkdir -p "$HOME/.cache"
  ln -s "$HOME/precious" "$HOME/.cache/link"
  safe_remove "$HOME/.cache/link"
  [ ! -L "$HOME/.cache/link" ]
  [ -f "$HOME/precious/data" ]
}

@test "safe_remove cleans around a whitelisted descendant" {
  mkfile "$HOME/.cache/app/junk" 4
  mkfile "$HOME/.cache/app/keep/me" 4
  mkdir -p "$CONFIG_DIR"
  echo '~/.cache/app/keep' >"$WHITELIST_FILE"
  whitelist_load
  safe_remove "$HOME/.cache/app"
  [ ! -e "$HOME/.cache/app/junk" ]
  [ -f "$HOME/.cache/app/keep/me" ]
}

@test "safe_remove in a dry run removes nothing" {
  mkfile "$HOME/junk/a" 4
  DRY_RUN=1 safe_remove "$HOME/junk"
  [ -f "$HOME/junk/a" ]
}

@test "a refused path returns failure and is left alone" {
  mkfile "$HOME/a/file" 4
  run safe_remove "$HOME/a/../a"
  [ "$status" -eq 1 ]
  [ -f "$HOME/a/file" ]
}

@test "missing paths are a no-op" {
  safe_remove "$HOME/does-not-exist"
}
