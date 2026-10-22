#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  [[ -x $REPO_DIR/cli/bin/molarchy-analyze && -x $REPO_DIR/cli/bin/molarchy-status ]] ||
    skip "Go helpers not built (mise run build)"
  mkfile "$HOME/big/a" 256
  mkfile "$HOME/big/b" 128
  mkfile "$HOME/small/c" 8
}

teardown() {
  chmod -R u+rwx "$HOME" 2>/dev/null || true
}

@test "analyze --json sizes the tree, largest first, to the requested depth" {
  out=$(molarchy analyze "$HOME" --json --depth 1)
  jq -e '.schema == 1 and .scanStatus == "complete"' <<<"$out"
  [ "$(jq -r '.children[0].name' <<<"$out")" = big ]
  [ "$(jq '.children[0].bytes' <<<"$out")" -ge $((384 * 1024)) ]
  [ "$(jq '[.children[].children // empty] | length' <<<"$out")" = 0 ]
}

@test "analyze --json reports unreadable folders as partial" {
  mkdir -p "$HOME/locked/x"
  chmod 000 "$HOME/locked"
  out=$(molarchy analyze "$HOME" --json)
  chmod 755 "$HOME/locked"
  jq -e '.scanStatus == "partial" and (.errors | length) == 1' <<<"$out"
}

@test "trash-path moves to Trash through the safety layer and logs as analyze" {
  molarchy trash-path "$HOME/big"
  [ ! -e "$HOME/big" ]
  [ -e "$XDG_DATA_HOME/Trash/files/big" ]
  jq -se 'any(.[]; .cmd == "analyze" and .action == "trash" and .result == "ok")' \
    "$XDG_STATE_HOME/molarchy/operations.log"
}

@test "trash-path refuses \$HOME, system paths and whitelisted paths" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/small' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  run molarchy trash-path "$HOME"
  [ "$status" -ne 0 ]
  run molarchy trash-path /usr/share
  [ "$status" -ne 0 ]
  molarchy trash-path "$HOME/small"
  [ -f "$HOME/small/c" ]
  [ -d "$HOME" ]
}

@test "status prints JSON when piped, with a health score" {
  out=$(molarchy status)
  jq -e '.schema == 1 and (.health.score | type) == "number" and (.cpu.perCore | length) > 0 and .memory.totalBytes > 0' <<<"$out"
}

@test "status --watch streams one object per interval" {
  run timeout 3 "$REPO_DIR/cli/molarchy" status --json --watch --interval 500ms
  [ "${#lines[@]}" -ge 2 ]
  jq -e '.health' <<<"${lines[1]}"
}

@test "a missing helper binary says how to build it" {
  export MOLARCHY_LIB_DIR=$BATS_TEST_TMPDIR/pkg
  mkdir -p "$MOLARCHY_LIB_DIR"
  cp -r "$REPO_DIR/cli/lib" "$REPO_DIR/cli/commands" "$REPO_DIR/cli/categories" "$MOLARCHY_LIB_DIR/"
  run molarchy analyze
  [ "$status" -eq 1 ]
  [[ $output == *"mise run build"* ]]
}
