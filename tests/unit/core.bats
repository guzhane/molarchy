#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  load_libs
}

@test "human formats IEC sizes with one decimal" {
  [ "$(human 0)" = "0 B" ]
  [ "$(human 1023)" = "1023 B" ]
  [ "$(human 1536)" = "1.5 KiB" ]
  [ "$(human $((5 * 1024 * 1024 * 1024)))" = "5.0 GiB" ]
}

@test "parse_size accepts IEC forms and rejects garbage" {
  [ "$(parse_size 200M)" = 209715200 ]
  [ "$(parse_size 1GiB)" = 1073741824 ]
  [ "$(parse_size 512)" = 512 ]
  run parse_size 12X
  [ "$status" -ne 0 ]
  run parse_size ''
  [ "$status" -ne 0 ]
}

@test "parse_si_size reads docker-style decimal sizes" {
  [ "$(parse_si_size 715.5MB)" = 715500000 ]
  [ "$(parse_si_size 12kB)" = 12000 ]
  [ "$(parse_si_size 0B)" = 0 ]
}

@test "bytes_of sums existing paths and ignores missing ones" {
  mkfile "$HOME/a" 8
  mkfile "$HOME/d/b" 4
  [ "$(bytes_of "$HOME/a" "$HOME/d" "$HOME/missing")" = "$(expected_bytes "$HOME/a" "$HOME/d")" ]
  [ "$(bytes_of "$HOME/missing")" = 0 ]
}
