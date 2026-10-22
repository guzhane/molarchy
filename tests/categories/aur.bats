#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  mkfile "$HOME/.cache/yay/foo-bin/foo.pkg.tar.zst" 64
  mkfile "$HOME/.cache/yay/bar/src.tar.gz" 32
  mkfile "$HOME/.cache/paru/clone/baz/PKGBUILD" 8
}

@test "unavailable without yay or paru caches" {
  rm -rf "$HOME/.cache"
  [ "$(category_json "$(scan_only aur)" aur | jq -r .status)" = unavailable ]
}

@test "scan counts one item per package build dir" {
  c=$(category_json "$(scan_only aur)" aur)
  [ "$(jq '.items | length' <<<"$c")" = 3 ]
  [ "$(jq -r .note <<<"$c")" = "3 packages" ]
  [ "$(jq .bytes <<<"$c")" = "$(expected_bytes "$HOME"/.cache/yay/* "$HOME"/.cache/paru/clone/*)" ]
}

@test "clean empties the build dirs but keeps the roots" {
  clean_only aur >/dev/null
  [ -d "$HOME/.cache/yay" ]
  [ -z "$(ls -A "$HOME/.cache/yay")" ]
  [ -z "$(ls -A "$HOME/.cache/paru/clone")" ]
}

@test "whitelisted package survives" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/.cache/yay/foo-bin' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  clean_only aur >/dev/null
  [ -f "$HOME/.cache/yay/foo-bin/foo.pkg.tar.zst" ]
  [ ! -e "$HOME/.cache/yay/bar" ]
}

@test "dry run changes nothing" {
  before=$(tree)
  molarchy clean --only aur --yes --dry-run >/dev/null
  [ "$(tree)" = "$before" ]
}
