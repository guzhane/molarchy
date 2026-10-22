#!/usr/bin/env bats
# Root categories: pacman, orphans, journal, coredumps, tmp, snapshots.
# sudo is stubbed to run molarchy-root as the test user.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
}

@test "pacman: scan reads paccache's dry run; clean prunes through the helper" {
  export STUB_PACCACHE="12 30"
  mkfile "$MOLARCHY_PACMAN_CACHE_DIR/foo-1.0.pkg.tar.zst.old" 64
  mkfile "$MOLARCHY_PACMAN_CACHE_DIR/foo-1.1.pkg.tar.zst" 64
  c=$(category_json "$(scan_only pacman)" pacman)
  [ "$(jq .bytes <<<"$c")" = $((30 * 1048576)) ]
  [ "$(jq -r .note <<<"$c")" = "12 packages; keeps 1" ]
  [ "$(jq .needsRoot <<<"$c")" = true ]

  c=$(category_json "$(clean_only pacman)" pacman)
  [ "$(jq -r .result <<<"$c")" = cleaned ]
  grep -qx 'sudo -v' "$STUB_LOG"
  grep -q 'paccache -rq -c .* -k 1' "$STUB_LOG"
  grep -q 'paccache -rq -c .* -u -k 0' "$STUB_LOG"
  [ ! -e "$MOLARCHY_PACMAN_CACHE_DIR/foo-1.0.pkg.tar.zst.old" ]
  [ "$(jq .bytesFreed <<<"$c")" -gt 0 ]
}

@test "pacman_keep from config reaches the helper" {
  export STUB_PACCACHE="3 5" MOLARCHY_PACMAN_KEEP=2
  mkdir -p "$MOLARCHY_PACMAN_CACHE_DIR"
  clean_only pacman >/dev/null
  grep -q 'paccache -rq -c .* -k 2' "$STUB_LOG"
}

@test "orphans: lists each package with its size and removes them" {
  export STUB_ORPHANS="libfoo:2048 bar-debug:1024"
  c=$(category_json "$(scan_only orphans)" orphans)
  [ "$(jq .bytes <<<"$c")" = $((3072 * 1024)) ]
  [ "$(jq -r '[.items[].label] | join(",")' <<<"$c")" = "libfoo,bar-debug" ]
  [ "$(jq .review <<<"$c")" = true ]
  clean_only orphans >/dev/null
  grep -qx 'pacman -Rns --noconfirm -- libfoo bar-debug' "$STUB_LOG"
}

@test "orphans: the helper refuses a package that is not an orphan" {
  export STUB_ORPHANS="libfoo:10"
  run --separate-stderr "$REPO_DIR/cli/lib/molarchy-root" orphans-remove linux
  [ "$status" -eq 1 ]
  jq -e '.ok == false and (.error | test("not an orphan"))' <<<"$output"
  ! grep -q -- '-Rns' "$STUB_LOG"
}

@test "journal: only the part above journal_max counts; vacuum uses it" {
  export STUB_JOURNAL=500M
  c=$(category_json "$(scan_only journal)" journal)
  [ "$(jq .bytes <<<"$c")" = $((300 * 1048576)) ]
  c=$(category_json "$(clean_only journal)" journal)
  grep -q 'journalctl -q --vacuum-size=200M' "$STUB_LOG"
  [ "$(jq .bytesFreed <<<"$c")" = $((300 * 1048576)) ]
}

@test "journal: under the cap is empty" {
  export STUB_JOURNAL=150M
  [ "$(category_json "$(scan_only journal)" journal | jq -r .status)" = empty ]
}

@test "coredumps: names the programs; clean deletes only core.* files" {
  d=$MOLARCHY_COREDUMP_DIR
  mkfile "$d/core.fprintd.0.abc.1.1.zst" 32
  mkfile "$d/core.fprintd.0.abc.2.2.zst" 32
  mkfile "$d/core.slack.1000.abc.3.3.zst" 16
  mkfile "$d/not-a-core" 4
  c=$(category_json "$(scan_only coredumps)" coredumps)
  [ "$(jq -r .note <<<"$c")" = "3 dumps: fprintd, slack" ]
  clean_only coredumps >/dev/null
  [ -z "$(find "$d" -name 'core.*')" ]
  [ -f "$d/not-a-core" ]
}

@test "tmp: old files go, recent files and systemd-private dirs stay" {
  d=$MOLARCHY_VARTMP_DIR
  mkfile "$d/old.bin" 32
  mkfile "$d/new.bin" 16
  mkfile "$d/systemd-private-x/old" 8
  touch -d '30 days ago' "$d/old.bin" "$d/systemd-private-x/old"
  c=$(category_json "$(scan_only tmp)" tmp)
  [ "$(jq -r .note <<<"$c")" = "1 files older than 10 days" ]
  clean_only tmp >/dev/null
  [ ! -e "$d/old.bin" ]
  [ -f "$d/new.bin" ]
  [ -f "$d/systemd-private-x/old" ]
}

@test "snapshots: unsized, unticked, and pruned to snapshot_keep, oldest first" {
  printf 'SNAPPER_CONFIGS="root"\n' >"$MOLARCHY_SNAPPER_CONF"
  mkdir -p "$MOLARCHY_SNAPPER_CONFIG_DIR"
  printf 'NUMBER_LIMIT="5"\n' >"$MOLARCHY_SNAPPER_CONFIG_DIR/root"
  export STUB_SNAPSHOTS="0,no,no, 3,no,no,number 4,no,no,number 5,yes,no,number 6,no,no,number 7,no,yes,number 8,no,no,timeline"

  c=$(category_json "$(scan_only snapshots)" snapshots)
  [ "$(jq -r .status <<<"$c")" = ok ]
  [ "$(jq .sized <<<"$c")" = false ]
  [ "$(jq .defaultSelected <<<"$c")" = false ]

  # --yes alone skips it (unticked); --only picks it explicitly.
  molarchy clean --yes >/dev/null
  ! grep -q 'snapper -c root delete' "$STUB_LOG"
  c=$(category_json "$(clean_only snapshots)" snapshots)
  # Candidates 3,4,6 (5 is default, 7 active, 8 timeline); keep 2 newest -> delete 3.
  grep -qx 'snapper -c root delete 3' "$STUB_LOG"
}

@test "snapshots: a NUMBER_LIMIT within snapshot_keep has nothing to do" {
  printf 'SNAPPER_CONFIGS="root"\n' >"$MOLARCHY_SNAPPER_CONF"
  mkdir -p "$MOLARCHY_SNAPPER_CONFIG_DIR"
  printf 'NUMBER_LIMIT="2"\n' >"$MOLARCHY_SNAPPER_CONFIG_DIR/root"
  [ "$(category_json "$(scan_only snapshots)" snapshots | jq -r .status)" = empty ]
}

@test "without root, system categories are skipped and the rest still cleans" {
  export STUB_ORPHANS="libfoo:10" STUB_SUDO_FAIL=1
  mkfile "$HOME/.cache/node-gyp/x" 8
  run --separate-stderr molarchy clean --yes --json
  [ "$status" -eq 0 ]
  [[ $stderr == *"no root: skipping orphans"* ]]
  [ "$(category_json "$output" dev-caches | jq -r .result)" = cleaned ]
  [ -z "$(category_json "$output" orphans)" ]
}

@test "without root and nothing else to do, exit 5" {
  export STUB_ORPHANS="libfoo:10" STUB_SUDO_FAIL=1
  run molarchy clean --yes --only orphans
  [ "$status" -eq 5 ]
}

@test "root actions are logged" {
  export STUB_ORPHANS="libfoo:10"
  clean_only orphans >/dev/null
  jq -se 'any(.[]; .action == "root" and .target == "orphans-remove libfoo" and .result == "ok")' \
    "$XDG_STATE_HOME/molarchy/operations.log"
}

@test "the root helper rejects unknown actions and bad arguments" {
  run "$REPO_DIR/cli/lib/molarchy-root" rm-rf /
  [ "$status" -eq 1 ]
  run "$REPO_DIR/cli/lib/molarchy-root" journal-vacuum '1G; reboot'
  [ "$status" -eq 1 ]
  run "$REPO_DIR/cli/lib/molarchy-root" tmp-clear 0
  [ "$status" -eq 1 ]
  run "$REPO_DIR/cli/lib/molarchy-root" snapshots-prune '../etc' 2
  [ "$status" -eq 1 ]
}
