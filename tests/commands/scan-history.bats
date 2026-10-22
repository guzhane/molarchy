#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  mkfile "$HOME/.cache/thumbnails/a.png" 16
}

@test "scan writes scan.json atomically with mode 600 and deletes nothing" {
  before=$(tree)
  molarchy scan --quiet
  f=$XDG_CACHE_HOME/molarchy/scan.json
  [ "$(stat -c %a "$f")" = 600 ]
  n=$(ls "$REPO_DIR"/cli/categories/*.sh | wc -l)
  jq -e --argjson n "$n" '.schema == 1 and .mode == "scan" and (.categories | length) == $n' "$f"
  [ "$(tree)" = "$before" ]
  [ -z "$(find "$XDG_CACHE_HOME/molarchy" -name 'scan.json.*')" ]
}

@test "a filtered clean does not overwrite scan.json" {
  molarchy scan --quiet
  sum_before=$(md5sum <"$XDG_CACHE_HOME/molarchy/scan.json")
  molarchy clean --only trash --dry-run >/dev/null
  [ "$(md5sum <"$XDG_CACHE_HOME/molarchy/scan.json")" = "$sum_before" ]
}

@test "a category that hangs is reported as timeout, not fatal" {
  export MOLARCHY_CATEGORIES_DIR=$BATS_TEST_TMPDIR/cats
  mkdir -p "$MOLARCHY_CATEGORIES_DIR"
  cat >"$MOLARCHY_CATEGORIES_DIR/slow.sh" <<'EOF'
CATEGORY_ID=slow
CATEGORY_LABEL="Slow"
CATEGORY_GROUP=desktop
category_detect() { return 0; }
category_scan() { sleep 30; }
category_clean() { return 0; }
EOF
  MOLARCHY_CATEGORY_TIMEOUT=1 run --separate-stderr molarchy scan --json
  [ "$status" -eq 0 ]
  [ "$(category_json "$output" slow | jq -r .status)" = timeout ]
}

@test "history is empty before any clean" {
  run molarchy history
  [ "$output" = "No history yet." ]
}

@test "history groups a clean run with its freed total" {
  molarchy clean --yes >/dev/null
  run molarchy history
  [ "$status" -eq 0 ]
  [[ ${lines[1]} == *clean* ]]
  [[ ${lines[1]} == *KiB* ]]
  run molarchy history --json
  jq -se 'length >= 1' <<<"$output"
}

@test "history --since rejects bad durations" {
  run molarchy history --since tomorrow
  [ "$status" -eq 2 ]
}

@test "planned commands say so instead of failing obscurely" {
  run molarchy optimize
  [ "$status" -eq 2 ]
  [[ $output == *"planned but not built yet"* ]]
}
