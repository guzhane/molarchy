#!/usr/bin/env bats
# Categories that are plain "remove these paths": app-caches, browser-binaries, trash.

setup() {
  load ../helpers
  setup_env
  mkfile "$HOME/.cache/thumbnails/large/a.png" 16
  mkfile "$HOME/.cache/mesa_shader_cache/b" 32
  mkfile "$HOME/.cache/ms-playwright/chromium-1248/chrome" 64
  mkfile "$HOME/.cache/ms-playwright/ffmpeg-1011/ffmpeg" 8
  mkfile "$HOME/.local/share/Trash/files/old.txt" 24
  mkfile "$HOME/.local/share/Trash/info/old.txt.trashinfo" 4
}

@test "app-caches scans and cleans thumbnails and shaders" {
  c=$(category_json "$(scan_only app-caches)" app-caches)
  [ "$(jq .bytes <<<"$c")" = "$(expected_bytes "$HOME/.cache/thumbnails" "$HOME/.cache/mesa_shader_cache")" ]
  clean_only app-caches >/dev/null
  [ ! -e "$HOME/.cache/thumbnails" ]
  [ ! -e "$HOME/.cache/mesa_shader_cache" ]
}

@test "browser-binaries lists each downloaded browser" {
  c=$(category_json "$(scan_only browser-binaries)" browser-binaries)
  [ "$(jq '.items | length' <<<"$c")" = 2 ]
  [ "$(jq -r .note <<<"$c")" = playwright ]
  clean_only browser-binaries >/dev/null
  [ -d "$HOME/.cache/ms-playwright" ]
  [ -z "$(ls -A "$HOME/.cache/ms-playwright")" ]
}

@test "trash empties files and info but keeps the trash dirs" {
  c=$(category_json "$(scan_only trash)" trash)
  [ "$(jq -r .note <<<"$c")" = "1 items" ]
  clean_only trash >/dev/null
  [ -d "$HOME/.local/share/Trash/files" ]
  [ -z "$(ls -A "$HOME/.local/share/Trash/files")" ]
  [ -z "$(ls -A "$HOME/.local/share/Trash/info")" ]
}

@test "dry run of everything changes nothing" {
  before=$(tree)
  molarchy clean --yes --dry-run >/dev/null
  [ "$(tree)" = "$before" ]
}
