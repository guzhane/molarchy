#!/usr/bin/env bats

setup() {
  load ../helpers
  setup_env
  export STUB_PACKAGES="firefox code"
  for d in "$HOME/.config/firefox-thing" "$HOME/.config/goneapp" "$HOME/.local/share/oldtool" \
    "$HOME/.config/fish" "$HOME/.cache/freshapp" "$HOME/.config/code-oss"; do
    mkfile "$d/data" 8
  done
  # Everything is old except freshapp.
  find "$HOME" -exec touch -d '60 days ago' {} +
  touch "$HOME/.cache/freshapp/data"
}

leftover_paths() { category_json "$(scan_only leftovers)" leftovers | jq -r '[.items[].path | sub("^" + env.HOME + "/"; "")] | sort | join(",")'; }

@test "leftovers: only old folders matching nothing installed or kept" {
  # firefox-thing and code-oss match installed packages by prefix; fish is kept;
  # freshapp was touched recently.
  [ "$(leftover_paths)" = ".config/goneapp,.local/share/oldtool" ]
}

@test "leftovers: a binary on PATH counts as installed" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s /bin/true "$BATS_TEST_TMPDIR/bin/goneapp"
  PATH=$BATS_TEST_TMPDIR/bin:$PATH
  [ "$(leftover_paths)" = ".local/share/oldtool" ]
}

@test "leftovers: unticked, so --yes alone leaves them" {
  molarchy clean --yes >/dev/null
  [ -d "$HOME/.config/goneapp" ]
}

@test "leftovers: a review keeps unselected folders and trashes the selected one" {
  export MOLARCHY_SELECTION="$HOME/.config/goneapp"
  molarchy clean --only leftovers --yes >/dev/null
  [ ! -e "$HOME/.config/goneapp" ]
  [ -d "$HOME/.local/share/oldtool" ]
  # Trashed, not deleted.
  [ -e "$XDG_DATA_HOME/Trash/files/goneapp" ]
}

@test "flatpak: runtimes in use and their extensions are not counted" {
  c=$(category_json "$(scan_only flatpak)" flatpak)
  [ "$(jq -r '[.items[].label] | join(",")' <<<"$c")" = org.kde.Platform ]
  [ "$(jq .bytes <<<"$c")" = 900000000 ]
}

@test "flatpak: clean defers to flatpak uninstall --unused" {
  clean_only flatpak >/dev/null
  grep -qx 'flatpak uninstall --unused -y --noninteractive' "$STUB_LOG"
}
