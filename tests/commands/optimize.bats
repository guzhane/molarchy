#!/usr/bin/env bats
# Every tool optimize drives is stubbed (tests/stubs/_tools); sudo runs the
# root helper as the test user.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  export MOLARCHY_PACMAN_DB_LOCK=$SYS/db.lck MOLARCHY_VM_DIR=$SYS/vm
  mkdir -p "$SYS/vm"
}

opt() { molarchy optimize "$@" --json 2>/dev/null; }
task() { jq -c --arg id "$2" '.tasks[] | select(.id == $id)' <<<"$1"; }
result() { task "$1" "$2" | jq -r .result; }

@test "--yes runs what applies and skips the rest with a reason" {
  run --separate-stderr molarchy optimize --yes --json
  [ "$status" -eq 0 ]
  [ "$(jq '.tasks | length' <<<"$output")" = 13 ]
  for id in trim memory dns-flush font-cache failed-units smart pacman-db; do
    [ "$(result "$output" "$id")" = done ] || { echo "$id: $(task "$output" "$id")"; false; }
  done
  [ "$(task "$output" btrfs-scrub | jq -r .reason)" = "root is not btrfs" ]
  [ "$(task "$output" icon-cache | jq -r .reason)" = "no user icon themes" ]
  [ "$(task "$output" trim | jq -r .detail)" = "1 filesystems, 1.0GiB trimmed" ]
  [ "$(task "$output" smart | jq -r .detail)" = "nvme0n1: PASSED" ]
  [ "$(task "$output" docker | jq -r .reason)" = "docker daemon not reachable" ]
  [ "$(cat "$SYS/vm/drop_caches")" = 3 ]
  [[ $(task "$output" memory | jq -r .detail) == "page cache dropped, "*" more available" ]]
  grep -qx 'fstrim -av' "$STUB_LOG"
  grep -qx 'resolvectl flush-caches' "$STUB_LOG"
  grep -qx 'fc-cache -f' "$STUB_LOG"
}

@test "a dry run and a run without a terminal change nothing" {
  out=$(opt --dry-run)
  [ "$(result "$out" trim)" = would-run ]
  [ "$(result "$out" font-cache)" = would-run ]
  [ "$(result "$out" memory)" = would-run ]
  [ "$(result "$out" failed-units)" = done ]
  [ ! -e "$SYS/vm/drop_caches" ]
  run --separate-stderr molarchy optimize
  [ "$status" -eq 0 ]
  [[ $stderr == *"nothing was changed"* ]]
  ! grep -qE '^(fstrim|fc-cache|resolvectl flush|sudo)' "$STUB_LOG"
}

@test "trim is left to fstrim.timer when that is active" {
  export STUB_ACTIVE="systemd-resolved fstrim.timer"
  out=$(opt --yes --only trim)
  [ "$(result "$out" trim)" = skipped ]
  [ "$(jq '.tasks | length' <<<"$out")" = 1 ]
  ! grep -q '^fstrim' "$STUB_LOG"
}

@test "without root, root tasks are skipped and the rest still run" {
  export STUB_SUDO_FAIL=1
  run --separate-stderr molarchy optimize --yes --json
  [ "$status" -eq 0 ]
  [ "$(result "$output" trim)" = skipped ]
  [ "$(task "$output" smart | jq -r .reason)" = "root not granted" ]
  [ "$(result "$output" font-cache)" = done ]
}

@test "a failing tool gives exit 3 with the reason, and later tasks still run" {
  export STUB_TOOL_FAIL=fc-cache
  run --separate-stderr molarchy optimize --yes --json
  [ "$status" -eq 3 ]
  [ "$(task "$output" font-cache | jq -r .reason)" = "fc-cache: simulated failure" ]
  [ "$(result "$output" failed-units)" = done ]
}

@test "a failing disk fails the smart task" {
  export STUB_SMART="FAILED!"
  run --separate-stderr molarchy optimize --yes --json --only smart
  [ "$status" -eq 3 ]
  [ "$(task "$output" smart | jq -r .reason)" = "nvme0n1: FAILED!" ]
}

@test "failed units are reported by name" {
  export STUB_FAILED_UNITS="foo.service bar.mount"
  out=$(opt --yes --only failed-units)
  [ "$(task "$out" failed-units | jq -r .detail)" = "foo.service, bar.mount" ]
}

@test "docker: reports what clean could prune and counts unused volumes, pruning nothing" {
  export STUB_DOCKER=1 STUB_DOCKER_VOLUMES="vol1 vol2"
  out=$(opt --yes --only docker)
  # 1GB dangling + 300MB build cache from the stub; containers and volumes are
  # counted, never included.
  [ "$(task "$out" docker | jq -r .detail)" = \
    "up to 1.2 GiB reclaimable (molarchy clean --only docker); 3 stopped containers (molarchy clean --only docker-containers); 2 unused volumes, kept (docker volume ls -f dangling=true)" ]
  ! grep -q 'prune' "$STUB_LOG"
  ! grep -q '^docker container rm' "$STUB_LOG"
}

@test "btrfs: an old scrub is restarted with --yes, a recent one is left" {
  export STUB_FSTYPE=btrfs STUB_SCRUB="$(date -d '90 days ago' '+%a %b %e %H:%M:%S %Y')"
  out=$(opt --yes --only btrfs-scrub)
  [ "$(task "$out" btrfs-scrub | jq -r .detail)" = "last scrub 90 days ago; scrub started" ]
  grep -qx 'btrfs scrub start /' "$STUB_LOG"

  : >"$STUB_LOG"
  export STUB_SCRUB="$(date -d '3 days ago' '+%a %b %e %H:%M:%S %Y')"
  out=$(opt --yes --only btrfs-scrub)
  [ "$(task "$out" btrfs-scrub | jq -r .detail)" = "last scrub 3 days ago" ]
  ! grep -q 'scrub start' "$STUB_LOG"
}

@test "btrfs: tight metadata is reported but --yes never starts a balance" {
  export STUB_FSTYPE=btrfs STUB_BTRFS_META=95
  out=$(opt --yes --only btrfs-alloc)
  [[ $(task "$out" btrfs-alloc | jq -r .detail) == "metadata 95% used, 50% unallocated; consider:"* ]]
  ! grep -q 'balance' "$STUB_LOG"
}

@test "pacman-db: counts .pacnew files and removes a stale lock only when pacman is not running" {
  export STUB_PACNEW="/etc/a.pacnew /etc/b.pacsave"
  touch "$MOLARCHY_PACMAN_DB_LOCK"
  STUB_RUNNING=pacman run --separate-stderr molarchy optimize --yes --json --only pacman-db
  [[ $(task "$output" pacman-db | jq -r .detail) == "2 .pacnew/.pacsave files (review with: pacdiff); pacman is running" ]]
  [ -e "$MOLARCHY_PACMAN_DB_LOCK" ]

  out=$(opt --dry-run --only pacman-db)
  [ -e "$MOLARCHY_PACMAN_DB_LOCK" ]

  out=$(opt --yes --only pacman-db)
  [[ $(task "$out" pacman-db | jq -r .detail) == *"removed stale db.lck" ]]
  [ ! -e "$MOLARCHY_PACMAN_DB_LOCK" ]
}

@test "the root helper refuses unknown optimize tasks and extra arguments" {
  run "$REPO_DIR/cli/lib/molarchy-root" optimize "rm -rf /"
  [ "$status" -eq 1 ]
  jq -e '.ok == false' <<<"$output"
  run "$REPO_DIR/cli/lib/molarchy-root" optimize trim /dev/sda
  [ "$status" -eq 1 ]
}

@test "an unknown task is a usage error; --list names them all" {
  run molarchy optimize --only nope
  [ "$status" -eq 2 ]
  [ "$(molarchy optimize --list | wc -l)" = 13 ]
}
