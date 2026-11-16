#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  export STUB_PACKAGES="goneapp firefox sharedtool"
  export STUB_PKG_FILES="goneapp:/usr/bin/goneapp,/usr/bin/gonectl,/usr/bin/sharedtool"
  mkfile "$HOME/.config/goneapp/settings" 8
  mkfile "$HOME/.cache/goneapp/blob" 32
  mkfile "$HOME/.local/share/goneapp/db" 16
  mkfile "$HOME/.local/state/gonectl/log" 4
  mkfile "$HOME/.config/autostart/goneapp.desktop" 1
  # Not goneapp's: another package, and a name another package still answers to.
  mkfile "$HOME/.config/firefox/prefs" 8
  mkfile "$HOME/.config/sharedtool/conf" 8
  mkfile "$HOME/.config/goneapp-extras/x" 8
  printf 'alias g=gonectl\nexport EDITOR=vim\n' >"$HOME/.bashrc"
}

plan() { molarchy uninstall "$@" --dry-run --json 2>/dev/null; }
kinds() { jq -r --arg h "$HOME/" '[.apps[0].leftovers[] | "\(.kind):\(.path | sub("^" + $h; "")):\(.selected)"] | sort | join(" ")'; }

@test "--list --json covers packages, flatpaks and Omarchy web apps" {
  export STUB_FLATPAKS="org.foo.Bar:Bar"
  mkdir -p "$XDG_DATA_HOME/applications"
  printf '[Desktop Entry]\nName=Chat\nExec=omarchy-launch-webapp "https://chat.example"\n' >"$XDG_DATA_HOME/applications/Chat.desktop"
  printf '[Desktop Entry]\nName=Top\nExec=xdg-terminal-exec --app-id=TUI.top -e btop\n' >"$XDG_DATA_HOME/applications/Top.desktop"
  printf '[Desktop Entry]\nName=Plain\nExec=plain\n' >"$XDG_DATA_HOME/applications/plain.desktop"
  out=$(molarchy uninstall --list --json)
  [ "$(jq -r '[.[] | "\(.source):\(.id)"] | sort | join(" ")' <<<"$out")" = \
    "flatpak:org.foo.Bar pacman:firefox pacman:goneapp pacman:sharedtool tui:Top webapp:Chat" ]
  [ "$(jq '.[] | select(.id == "goneapp") | .sizeBytes' <<<"$out")" = 1048576 ]
  [ "$(jq '.[] | select(.id == "org.foo.Bar") | .sizeBytes' <<<"$out")" = 2000000 ]
}

@test "a dry run plans leftovers by kind and changes nothing" {
  before=$(tree)
  out=$(plan goneapp)
  [ "$(kinds <<<"$out")" = \
    "cache:.cache/goneapp:true config:.config/goneapp:false data:.local/share/goneapp:false data:.local/state/gonectl:false launcher:.config/autostart/goneapp.desktop:true" ]
  [ "$(jq -r '.apps[0].references | join(",")' <<<"$out")" = "$HOME/.bashrc:1" ]
  [ "$(tree)" = "$before" ]
  ! grep -q 'pacman -Rns' "$STUB_LOG"
  [ ! -s "$XDG_STATE_HOME/molarchy/operations.log" ]
}

@test "without a terminal and without --yes nothing is uninstalled" {
  before=$(tree)
  run --separate-stderr molarchy uninstall goneapp
  [ "$status" -eq 0 ]
  [[ $stderr == *"nothing was uninstalled"* ]]
  [ "$(tree)" = "$before" ]
  ! grep -q 'pacman -Rns' "$STUB_LOG"
}

@test "--yes removes the package, trashes cache and launcher, keeps config and data" {
  run --separate-stderr molarchy uninstall goneapp --yes --json
  [ "$status" -eq 0 ]
  grep -qx 'sudo pacman -Rns --noconfirm -- goneapp' "$STUB_LOG"
  jq -e '.apps[0].result == "removed" and .freedBytes > 0' <<<"$output"
  [ ! -e "$HOME/.cache/goneapp" ]
  [ ! -e "$HOME/.config/autostart/goneapp.desktop" ]
  [ -e "$XDG_DATA_HOME/Trash/files/goneapp" ]
  [ -f "$HOME/.config/goneapp/settings" ]
  [ -f "$HOME/.local/share/goneapp/db" ]
  [ -f "$HOME/.config/firefox/prefs" ]
  [ -f "$HOME/.config/sharedtool/conf" ]
  [ -f "$HOME/.config/goneapp-extras/x" ]
  [ "$(cat "$HOME/.bashrc")" = "$(printf 'alias g=gonectl\nexport EDITOR=vim')" ]
  jq -se 'any(.[]; .cmd == "uninstall" and .action == "trash" and .result == "ok")' \
    "$XDG_STATE_HOME/molarchy/operations.log"
}

@test "--with-data --permanent deletes config and data too, bypassing the Trash" {
  molarchy uninstall goneapp --yes --with-data --permanent >/dev/null
  [ ! -e "$HOME/.config/goneapp" ]
  [ ! -e "$HOME/.local/share/goneapp" ]
  [ ! -e "$HOME/.local/state/gonectl" ]
  [ ! -e "$XDG_DATA_HOME/Trash/files/goneapp" ]
  [ -f "$HOME/.config/firefox/prefs" ]
}

@test "whitelisted leftovers survive" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/.cache/goneapp' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  molarchy uninstall goneapp --yes --with-data >/dev/null
  [ -f "$HOME/.cache/goneapp/blob" ]
  [ ! -e "$HOME/.config/goneapp" ]
}

@test "when the package manager fails, the app's files are left alone" {
  export STUB_PACMAN_FAIL=1
  before=$(tree)
  run --separate-stderr molarchy uninstall goneapp --yes --with-data --json
  [ "$status" -eq 3 ]
  jq -e '.apps[0].result == "failed" and .freedBytes == 0' <<<"$output"
  [ "$(tree)" = "$before" ]
}

@test "a package something else needs is refused before anything is touched" {
  export STUB_REQUIRED_BY="goneapp:bigsuite"
  before=$(tree)
  run molarchy uninstall goneapp --yes --with-data
  [ "$status" -eq 1 ]
  [[ $output == *"cannot uninstall goneapp: it is required by bigsuite"* ]]
  [ "$(tree)" = "$before" ]
  ! grep -q 'pacman -Rns' "$STUB_LOG"
}

@test "an app that is not installed is a usage error" {
  run molarchy uninstall nosuchapp --yes
  [ "$status" -eq 2 ]
  [[ $output == *"nothing installed matches 'nosuchapp'"* ]]
}

@test "shared names from the keep list are never an app's leftovers" {
  # A package that ships a `fish` helper must not claim ~/.config/fish.
  export STUB_PKG_FILES="goneapp:/usr/bin/goneapp,/usr/bin/fontconfig"
  mkfile "$HOME/.config/fontconfig/fonts.conf" 4
  out=$(plan goneapp --with-data)
  [[ $(kinds <<<"$out") != *fontconfig* ]]
}

@test "flatpak: uninstalls by id or short name and offers ~/.var/app" {
  export STUB_FLATPAKS="org.foo.Bar:Bar"
  mkfile "$HOME/.var/app/org.foo.Bar/data/x" 8
  mkfile "$HOME/.cache/org.foo.Bar/y" 8
  out=$(plan bar)
  [ "$(jq -r '.apps[0].id' <<<"$out")" = org.foo.Bar ]
  [ "$(kinds <<<"$out")" = "cache:.cache/org.foo.Bar:true data:.var/app/org.foo.Bar:false" ]
  molarchy uninstall org.foo.Bar --yes >/dev/null
  grep -qx 'flatpak uninstall -y --noninteractive org.foo.Bar' "$STUB_LOG"
  [ ! -e "$HOME/.cache/org.foo.Bar" ]
  [ -d "$HOME/.var/app/org.foo.Bar" ]
}

@test "web app: removes the launcher and its icon" {
  mkdir -p "$XDG_DATA_HOME/applications" "$XDG_DATA_HOME/icons/hicolor/256x256/apps"
  printf '[Desktop Entry]\nName=My Chat\nExec=omarchy-launch-webapp "https://chat.example"\n' >"$XDG_DATA_HOME/applications/My Chat.desktop"
  mkfile "$XDG_DATA_HOME/icons/hicolor/256x256/apps/my-chat.png" 4
  molarchy uninstall "My Chat" --yes >/dev/null
  [ ! -e "$XDG_DATA_HOME/applications/My Chat.desktop" ]
  [ ! -e "$XDG_DATA_HOME/icons/hicolor/256x256/apps/my-chat.png" ]
}

@test "an unreadable whitelist stops uninstall with exit 10" {
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/x' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  chmod 000 "$XDG_CONFIG_HOME/molarchy/whitelist"
  run molarchy uninstall goneapp --yes
  chmod 600 "$XDG_CONFIG_HOME/molarchy/whitelist"
  [ "$status" -eq 10 ]
  ! grep -q 'pacman -Rns' "$STUB_LOG"
}
