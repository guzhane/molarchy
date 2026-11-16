#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  mkfile "$HOME/.cache/thumbnails/a.png" 16
  mkfile "$HOME/.cache/node-gyp/headers" 32
}

teardown() {
  chmod -R u+w "$HOME" 2>/dev/null || true
}

@test "without a terminal and without --yes, nothing is deleted" {
  before=$(tree)
  run --separate-stderr molarchy clean
  [ "$status" -eq 0 ]
  [[ $stderr == *"nothing was cleaned"* ]]
  [ "$(tree)" = "$before" ]
}

@test "--json alone reports without deleting" {
  before=$(tree)
  run --separate-stderr molarchy clean --json
  [ "$status" -eq 0 ]
  jq -e '.mode == "scan" and .totalBytes > 0' <<<"$output"
  [ "$(tree)" = "$before" ]
}

@test "--yes cleans every default-ticked category" {
  run --separate-stderr molarchy clean --yes --json
  [ "$status" -eq 0 ]
  jq -e '.mode == "clean" and .freedBytes > 0' <<<"$output"
  jq -e 'all(.categories[]; .result == "cleaned")' <<<"$output"
  [ ! -e "$HOME/.cache/thumbnails" ]
  [ ! -e "$HOME/.cache/node-gyp" ]
}

@test "--except leaves a category alone" {
  molarchy clean --yes --except app-caches >/dev/null
  [ -f "$HOME/.cache/thumbnails/a.png" ]
  [ ! -e "$HOME/.cache/node-gyp" ]
}

@test "exclude_categories in config is honoured" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo 'exclude_categories = app-caches' >"$XDG_CONFIG_HOME/molarchy/config"
  molarchy clean --yes >/dev/null
  [ -f "$HOME/.cache/thumbnails/a.png" ]
}

@test "an unknown category is a usage error" {
  run molarchy clean --only nope
  [ "$status" -eq 2 ]
  [[ $output == *"unknown category 'nope'"* ]]
}

@test "an unreadable whitelist stops the run before anything happens" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/x' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  chmod 000 "$XDG_CONFIG_HOME/molarchy/whitelist"
  before=$(tree)
  run molarchy clean --yes
  [ "$status" -eq 10 ]
  [ "$(tree)" = "$before" ]
}

@test "a run already holding the lock gives exit 11" {
  mkdir -p "$XDG_CACHE_HOME/molarchy"
  exec 7>"$XDG_CACHE_HOME/molarchy/scan.lock"
  flock -n 7
  run molarchy clean --yes
  exec 7>&-
  [ "$status" -eq 11 ]
}

@test "a lock held briefly is waited for when a wait is allowed; scan never waits" {
  mkdir -p "$XDG_CACHE_HOME/molarchy"
  (
    exec 7>"$XDG_CACHE_HOME/molarchy/scan.lock"
    flock -n 7
    sleep 2
  ) &
  sleep 0.5
  MOLARCHY_LOCK_WAIT=20 run molarchy scan --quiet
  [ "$status" -eq 11 ]
  MOLARCHY_LOCK_WAIT=20 run molarchy clean --yes --quiet
  wait
  [ "$status" -eq 0 ]
}

@test "a failed deletion gives exit 3 and the rest still cleans" {
  chmod 555 "$HOME/.cache/thumbnails"
  run --separate-stderr molarchy clean --yes --json
  [ "$status" -eq 3 ]
  [ "$(category_json "$output" app-caches | jq -r .result)" = failed ]
  [ "$(category_json "$output" dev-caches | jq -r .result)" = cleaned ]
}

@test "deletions are logged; dry runs and MOLARCHY_NO_OPLOG are not" {
  molarchy clean --yes --dry-run >/dev/null
  [ ! -s "$XDG_STATE_HOME/molarchy/operations.log" ]

  molarchy clean --yes >/dev/null
  log=$XDG_STATE_HOME/molarchy/operations.log
  [ "$(stat -c %a "$log")" = 600 ]
  jq -se 'length > 0 and all(.[]; .cmd == "clean" and .result == "ok" and .run != "" and .category != null)' "$log"
  jq -se 'map(.target) | index("'"$HOME"'/.cache/node-gyp") != null' "$log"
}

@test "molarchy itself turns into a no-op on a second run" {
  molarchy clean --yes >/dev/null
  run --separate-stderr molarchy clean --yes --json
  [ "$status" -eq 0 ]
  jq -e '.totalBytes == 0' <<<"$output"
}

@test "Ctrl-C while cleaning finishes the item in hand, reports it and exits 130" {
  # Two throwaway categories; the first interrupts the run between its items.
  cats=$BATS_TEST_TMPDIR/cats
  mkdir -p "$cats"
  for id in aaa bbb; do
    mkfile "$HOME/.cache/int-$id/one" 16
    mkfile "$HOME/.cache/int-$id/two" 16
    cat >"$cats/$id.sh" <<EOF
CATEGORY_ID=$id
CATEGORY_LABEL="Test $id"
CATEGORY_GROUP=desktop
CATEGORY_ORDER=1
category_detect() { return 0; }
category_scan() { add_item "\$HOME/.cache/int-$id/one"; add_item "\$HOME/.cache/int-$id/two"; }
category_clean() {
  safe_remove "\$HOME/.cache/int-$id/one"
  [[ $id != aaa ]] || kill -INT 0
  safe_remove "\$HOME/.cache/int-$id/two"
}
EOF
  done
  one=$(expected_bytes "$HOME/.cache/int-aaa/one")

  # setsid: the signal goes to molarchy's own process group, as a terminal's would.
  MOLARCHY_CATEGORIES_DIR=$cats run --separate-stderr setsid -w "$REPO_DIR/cli/molarchy" clean --yes --json
  [ "$status" -eq 130 ]
  [ ! -e "$HOME/.cache/int-aaa/one" ]
  [ -f "$HOME/.cache/int-aaa/two" ]
  [ -f "$HOME/.cache/int-bbb/one" ]
  c=$(category_json "$output" aaa)
  [ "$(jq -r .result <<<"$c")" = failed ]
  [ "$(jq -r .reason <<<"$c")" = interrupted ]
  [ "$(jq .bytesFreed <<<"$c")" = "$one" ]
  [ -z "$(category_json "$output" bbb)" ]
  jq -se 'map(select(.target | endswith("int-aaa/one"))) | length == 1 and .[0].result == "ok"' \
    "$XDG_STATE_HOME/molarchy/operations.log"
}

@test "scans run at low CPU and disk priority and don't hold the run lock" {
  cats=$BATS_TEST_TMPDIR/cats
  mkdir -p "$cats"
  cat >"$cats/probe.sh" <<'EOF'
CATEGORY_ID=probe
CATEGORY_LABEL="Probe"
CATEGORY_GROUP=desktop
category_detect() { return 0; }
category_scan() {
  NOTE="nice $(nice) io $(ionice -p $$ | cut -d: -f1) lock $([[ -e /proc/$$/fd/9 ]] && echo held || echo free)"
  add_item_bytes 1 probe:x
}
category_clean() { return 0; }
EOF
  out=$(MOLARCHY_CATEGORIES_DIR=$cats molarchy clean --dry-run --json)
  [ "$(category_json "$out" probe | jq -r .note)" = "nice 10 io idle lock free" ]
}
