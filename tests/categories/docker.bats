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

@test "scan counts dangling images and build cache, never tagged images, containers or volumes" {
  export STUB_DOCKER=1
  c=$(category_json "$(scan_only docker)" docker)
  [ "$(jq .bytes <<<"$c")" = $((1000000000 + 300000000)) ]
  [ "$(jq -r .note <<<"$c")" = "up to; containers and volumes kept" ]
}

@test "clean prunes dangling images and build cache only" {
  export STUB_DOCKER=1
  c=$(category_json "$(clean_only docker)" docker)
  [ "$(jq .bytesFreed <<<"$c")" = $((1000000000 + 300000000)) ]
  grep -qx 'docker image prune -f' "$STUB_LOG"
  grep -qx 'docker builder prune -f' "$STUB_LOG"
  ! grep -q 'container' "$STUB_LOG"
  ! grep -q 'volume' "$STUB_LOG"
  ! grep -q -- ' -a$' "$STUB_LOG"
}

@test "clean reads the total buildx prints for a builder prune" {
  export STUB_DOCKER=1 STUB_DOCKER_BUILDX=1
  c=$(category_json "$(clean_only docker)" docker)
  [ "$(jq .bytesFreed <<<"$c")" = $((1000000000 + 300000000)) ]
}

@test "clean measures the build cache itself when prune's summary can't be read" {
  export STUB_DOCKER=1 STUB_DOCKER_BUILDX=silent
  c=$(category_json "$(clean_only docker)" docker)
  [ "$(jq .bytesFreed <<<"$c")" = $((1000000000 + 250000000)) ]
  jq -se 'any(.[]; .target == "docker builder prune -f" and .bytes == 250000000)' \
    "$XDG_STATE_HOME/molarchy/operations.log"
}

@test "dry run runs no prune" {
  export STUB_DOCKER=1
  molarchy clean --only docker --yes --dry-run >/dev/null
  ! grep -q prune "$STUB_LOG"
}

@test "containers: unavailable when the daemon is unreachable" {
  c=$(category_json "$(scan_only docker-containers)" docker-containers)
  [ "$(jq -r .status <<<"$c")" = unavailable ]
}

@test "containers: stopped ones that hold space are listed, unticked, for review" {
  export STUB_DOCKER=1
  c=$(category_json "$(scan_only docker-containers)" docker-containers)
  [ "$(jq .bytes <<<"$c")" = $((12000 + 3000000)) ]
  [ "$(jq -r '[.items[].label] | join(",")' <<<"$c")" = "web-1,db-1" ]
  [ "$(jq .defaultSelected <<<"$c")" = false ]
  [ "$(jq .review <<<"$c")" = true ]
}

@test "containers: a plain clean --yes leaves them alone" {
  export STUB_DOCKER=1
  molarchy clean --yes --json >/dev/null
  ! grep -q '^docker container rm' "$STUB_LOG"
  ! grep -q 'container prune' "$STUB_LOG"
}

@test "containers: asked for by id, each is removed without force" {
  export STUB_DOCKER=1
  c=$(category_json "$(clean_only docker-containers)" docker-containers)
  [ "$(jq -r .result <<<"$c")" = cleaned ]
  [ "$(jq .bytesFreed <<<"$c")" = $((12000 + 3000000)) ]
  grep -qx 'docker container rm aaa111' "$STUB_LOG"
  grep -qx 'docker container rm bbb222' "$STUB_LOG"
  ! grep -q 'ccc333' <(grep '^docker container rm' "$STUB_LOG")
  ! grep -q -- ' -f' <(grep '^docker container rm' "$STUB_LOG")
}

@test "containers: one docker refuses is reported and the rest still go" {
  export STUB_DOCKER=1 STUB_DOCKER_RM_FAIL=aaa111
  run molarchy clean --only docker-containers --yes --json
  [ "$status" -eq 3 ]
  c=$(category_json "$(grep '^{' <<<"$output" | tail -n1)" docker-containers)
  [ "$(jq -r .result <<<"$c")" = failed ]
  [ "$(jq .bytesFreed <<<"$c")" = 3000000 ]
}

@test "containers: dry run removes nothing" {
  export STUB_DOCKER=1
  molarchy clean --only docker-containers --yes --dry-run >/dev/null
  ! grep -q '^docker container rm' "$STUB_LOG"
}
