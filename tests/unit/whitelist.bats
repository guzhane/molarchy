#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  load_libs
  mkdir -p "$CONFIG_DIR"
}

@test "~ entries expand and protect the path and its contents" {
  echo '~/.cache/keep' >"$WHITELIST_FILE"
  whitelist_load
  whitelist_protects "$HOME/.cache/keep"
  whitelist_protects "$HOME/.cache/keep/deep/file"
  ! whitelist_protects "$HOME/.cache/other"
  ! whitelist_protects "$HOME/.cache"
}

@test "globs match" {
  echo "$HOME/.cache/mesa*" >"$WHITELIST_FILE"
  whitelist_load
  whitelist_protects "$HOME/.cache/mesa_shader_cache"
  ! whitelist_protects "$HOME/.cache/qtshadercache"
}

@test "descendant detection for literal and glob entries" {
  printf '%s\n' "$HOME/.cache/a/keep" "$HOME/.cache/*/pinned" >"$WHITELIST_FILE"
  mkdir -p "$HOME/.cache/b/pinned" "$HOME/.cache/c"
  whitelist_load
  whitelist_has_descendant "$HOME/.cache/a"
  whitelist_has_descendant "$HOME/.cache/b"
  ! whitelist_has_descendant "$HOME/.cache/c"
}

@test "an unreadable whitelist fails closed with exit 10" {
  echo '~/x' >"$WHITELIST_FILE"
  chmod 000 "$WHITELIST_FILE"
  run whitelist_load
  [ "$status" -eq 10 ]
}

@test "a relative entry fails closed with exit 10" {
  echo 'relative/path' >"$WHITELIST_FILE"
  run whitelist_load
  [ "$status" -eq 10 ]
}

@test "add and rm edit the file" {
  whitelist_cmd add "$HOME/.cache/x" >/dev/null
  grep -qxF "$HOME/.cache/x" "$WHITELIST_FILE"
  whitelist_cmd rm "$HOME/.cache/x" >/dev/null
  ! grep -qxF "$HOME/.cache/x" "$WHITELIST_FILE"
}
