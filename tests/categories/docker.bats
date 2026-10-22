#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
}

@test "unavailable when the daemon is unreachable" {
  c=$(category_json "$(scan_only docker)" docker)
  [ "$(jq -r .status <<<"$c")" = unavailable ]
  [ "$(jq -r .reason <<<"$c")" = "docker daemon not reachable" ]
}

@test "scan sums reclaimable space but never volumes" {
  export STUB_DOCKER=1
  c=$(category_json "$(scan_only docker)" docker)
  [ "$(jq .bytes <<<"$c")" = $((1500000000 + 12000 + 300000000)) ]
  [ "$(jq -r .note <<<"$c")" = "up to; volumes kept" ]
}

@test "clean prunes containers, dangling images and build cache only" {
  export STUB_DOCKER=1
  c=$(category_json "$(clean_only docker)" docker)
  [ "$(jq .bytesFreed <<<"$c")" = $((12000 + 1000000000 + 300000000)) ]
  grep -qx 'docker container prune -f' "$STUB_LOG"
  grep -qx 'docker image prune -f' "$STUB_LOG"
  grep -qx 'docker builder prune -f' "$STUB_LOG"
  ! grep -q 'volume' "$STUB_LOG"
  ! grep -q -- ' -a' "$STUB_LOG"
}

@test "dry run runs no prune" {
  export STUB_DOCKER=1
  molarchy clean --only docker --yes --dry-run >/dev/null
  ! grep -q prune "$STUB_LOG"
}
