#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  mkfile "$HOME/.cache/chromium/Default/Cache/data_1" 64
  mkfile "$HOME/.cache/mozilla/firefox/abc.default/cache2/entries/x" 32
  mkfile "$HOME/.mozilla/firefox/abc.default/places.sqlite" 16
  mkfile "$HOME/.config/chromium/Default/Cookies" 8
}

@test "scan lists each browser cache" {
  c=$(category_json "$(scan_only browsers)" browsers)
  [ "$(jq -r '[.items[].label] | sort | join(",")' <<<"$c")" = "Chromium,Firefox" ]
}

@test "a running browser is skipped and named in the note" {
  export STUB_RUNNING=firefox
  c=$(category_json "$(scan_only browsers)" browsers)
  [ "$(jq -r '[.items[].label] | join(",")' <<<"$c")" = Chromium ]
  [ "$(jq -r .note <<<"$c")" = "skips open: Firefox" ]
}

@test "clean removes caches only, never profiles or cookies" {
  clean_only browsers >/dev/null
  [ ! -e "$HOME/.cache/chromium" ]
  [ ! -e "$HOME/.cache/mozilla/firefox/abc.default/cache2" ]
  [ -f "$HOME/.mozilla/firefox/abc.default/places.sqlite" ]
  [ -f "$HOME/.config/chromium/Default/Cookies" ]
}

@test "dry run changes nothing" {
  before=$(tree)
  molarchy clean --only browsers --yes --dry-run >/dev/null
  [ "$(tree)" = "$before" ]
}
