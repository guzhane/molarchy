#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  mkfile "$HOME/.npm/_cacache/index/a" 64
  mkfile "$HOME/.cache/pnpm/metadata/b" 32
  mkfile "$HOME/.cache/mise/downloads/c" 128
  mkfile "$HOME/.cache/node-gyp/d" 16
  mkfile "$HOME/.cache/unrelated/keep" 8
}

@test "maven and huggingface are sized in the note but never counted or cleaned" {
  before=$(category_json "$(scan_only dev-caches)" dev-caches | jq .bytes)
  mkfile "$HOME/.m2/repository/org/lib.jar" 2048
  mkfile "$HOME/.cache/huggingface/hub/model.bin" 4096
  c=$(category_json "$(scan_only dev-caches)" dev-caches)
  [ "$(jq .bytes <<<"$c")" = "$before" ]
  [ "$(jq -r .note <<<"$c")" = "mise, npm, pnpm; kept: maven 2.0 MiB, huggingface 4.0 MiB" ]
  [ "$(jq '[.items[].label] | index("maven")' <<<"$c")" = null ]
  clean_only dev-caches >/dev/null
  [ -f "$HOME/.m2/repository/org/lib.jar" ]
  [ -f "$HOME/.cache/huggingface/hub/model.bin" ]
  [ ! -e "$HOME/.cache/node-gyp" ]
}

@test "unavailable when no known cache exists" {
  rm -rf "$HOME/.npm" "$HOME/.cache"
  out=$(scan_only dev-caches)
  [ "$(category_json "$out" dev-caches | jq -r .status)" = unavailable ]
}

@test "scan reports exact bytes and the largest tools" {
  out=$(scan_only dev-caches)
  c=$(category_json "$out" dev-caches)
  expected=$(expected_bytes "$HOME/.npm/_cacache" "$HOME/.cache/pnpm" "$HOME/.cache/mise" "$HOME/.cache/node-gyp")
  [ "$(jq .bytes <<<"$c")" = "$expected" ]
  [ "$(jq -r .note <<<"$c")" = "mise, npm, pnpm" ]
}

@test "clean uses tool commands where installed and removes the rest" {
  out=$(clean_only dev-caches)
  [ "$(category_json "$out" dev-caches | jq -r .result)" = cleaned ]
  grep -qx 'npm cache clean --force' "$STUB_LOG"
  grep -qx 'mise cache clear' "$STUB_LOG"
  [ -z "$(ls -A "$HOME/.npm/_cacache")" ]
  [ -z "$(ls -A "$HOME/.cache/mise")" ]
  [ ! -e "$HOME/.cache/pnpm" ]
  [ ! -e "$HOME/.cache/node-gyp" ]
  [ -f "$HOME/.cache/unrelated/keep" ]
}

@test "a failing tool is reported, and its cache is not deleted behind its back" {
  export STUB_NPM_FAIL=1
  run --separate-stderr clean_only dev-caches
  [ "$status" -eq 3 ]
  [[ $stderr == *EACCES* ]]
  [ "$(category_json "$output" dev-caches | jq -r .result)" = failed ]
  [ -f "$HOME/.npm/_cacache/index/a" ]
}

@test "whitelisted caches survive" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/.cache/pnpm' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  clean_only dev-caches >/dev/null
  [ -f "$HOME/.cache/pnpm/metadata/b" ]
  [ ! -e "$HOME/.cache/node-gyp" ]
}

@test "dry run changes nothing" {
  before=$(tree)
  molarchy clean --only dev-caches --yes --dry-run --json >/dev/null
  [ "$(tree)" = "$before" ]
  [ ! -e "$STUB_LOG" ] || ! grep -q 'cache clean' "$STUB_LOG"
}

@test "scanning never runs the tools themselves (they can write to \$HOME)" {
  for tool in go uv pnpm; do
    printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\nmkdir -p "$HOME/.touched-by-%s"\n' "$tool" "$tool" >"$BATS_TEST_TMPDIR/$tool"
    chmod +x "$BATS_TEST_TMPDIR/$tool"
  done
  PATH=$BATS_TEST_TMPDIR:$PATH
  before=$(tree)
  scan_only dev-caches >/dev/null
  [ "$(tree)" = "$before" ]
}
