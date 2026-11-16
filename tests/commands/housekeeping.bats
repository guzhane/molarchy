#!/usr/bin/env bats
# completion, update, remove and the pkexec path the panel uses.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
}

@test "completion prints a script for each shell and rejects others" {
  [[ $(molarchy completion fish) == *"complete -c molarchy"* ]]
  [[ $(molarchy completion bash) == *"complete -F _molarchy molarchy"* ]]
  [[ $(molarchy completion zsh) == "#compdef molarchy"* ]]
  run molarchy completion powershell
  [ "$status" -eq 2 ]
}

@test "the bash completion offers commands, flags and category ids" {
  source "$REPO_DIR/cli/completions/molarchy.bash"
  PATH=$REPO_DIR/cli:$PATH
  COMP_WORDS=(molarchy un) COMP_CWORD=1
  _molarchy
  [ "${COMPREPLY[*]}" = uninstall ]
  COMP_WORDS=(molarchy clean --only app-caches,tr) COMP_CWORD=3
  _molarchy
  [ "${COMPREPLY[*]}" = "app-caches,trash" ]
  COMP_WORDS=(molarchy optimize --only "") COMP_CWORD=3
  _molarchy
  [ "${#COMPREPLY[@]}" = 13 ]
}

@test "every command in the dispatcher is completed and documented" {
  for cmd in check clean scan purge installer uninstall optimize analyze status history completion update remove version; do
    molarchy --help | grep -q "^  $cmd " || { echo "usage lacks $cmd"; false; }
    for f in molarchy.fish molarchy.bash _molarchy; do
      grep -q "$cmd" "$REPO_DIR/cli/completions/$f" || { echo "$f lacks $cmd"; false; }
    done
  done
}

@test "update --dry-run names the method without touching the network" {
  run molarchy update --dry-run
  [ "$status" -eq 0 ]
  [[ $output == *"git pull --ff-only"* || $output == *"was not installed from"* ]]
}

@test "remove deletes molarchy's own folders only, and only with --yes" {
  mkfile "$HOME/.cache/thumbnails/a.png" 16
  mkdir -p "$XDG_CONFIG_HOME/molarchy"
  echo '~/Documents' >"$XDG_CONFIG_HOME/molarchy/whitelist"
  molarchy clean --yes >/dev/null
  [ -s "$XDG_STATE_HOME/molarchy/operations.log" ]

  run --separate-stderr molarchy remove
  [[ $stderr == *"nothing was deleted"* ]]
  [ -d "$XDG_STATE_HOME/molarchy" ]

  mkfile "$HOME/.config/other/keep" 1
  run molarchy remove --yes
  [ "$status" -eq 0 ]
  [[ $output == *"To remove the program itself"* ]]
  [ ! -e "$XDG_CONFIG_HOME/molarchy" ]
  [ ! -e "$XDG_CACHE_HOME/molarchy" ]
  [ ! -e "$XDG_STATE_HOME/molarchy" ]
  [ -f "$HOME/.config/other/keep" ]
}

@test "MOLARCHY_ROOT_VIA=pkexec sends root categories through pkexec, never sudo" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/usr/bin/env bash\necho "pkexec $*" >>"$STUB_LOG"\nexec "$@"\n' >"$BATS_TEST_TMPDIR/bin/pkexec"
  chmod +x "$BATS_TEST_TMPDIR/bin/pkexec"
  PATH=$BATS_TEST_TMPDIR/bin:$PATH
  export MOLARCHY_ROOT_VIA=pkexec STUB_JOURNAL=500M
  c=$(category_json "$(clean_only journal)" journal)
  [ "$(jq -r .result <<<"$c")" = cleaned ]
  grep -q "^pkexec $REPO_DIR/cli/lib/molarchy-root journal-vacuum 200M" "$STUB_LOG"
  ! grep -q '^sudo' "$STUB_LOG"
}

@test "check reports every command's dry run in one place and changes nothing" {
  mkfile "$HOME/.cache/thumbnails/a.png" 16
  mkfile "$HOME/Projects/old/package.json" 1
  mkfile "$HOME/Projects/old/node_modules/x" 64
  mkfile "$HOME/Downloads/arch.iso" 32
  find "$HOME/Projects" "$HOME/Downloads" -exec touch -d '60 days ago' {} +
  before=$(tree)
  run --separate-stderr molarchy check --json
  [ "$status" -eq 0 ]
  jq -e '.mode == "check" and (.clean.categories | length) > 0 and (.purge.projects | length) == 1
    and (.installer.files | length) == 1 and (.optimize.tasks | length) == 13' <<<"$output"
  # The total is what each command would take with its defaults.
  jq -e '.totalBytes == ([.clean.categories[] | select(.status == "ok" and .defaultSelected) | .bytes] | add)
    + ([.purge.projects[].artifacts[] | select(.selected) | .bytes] | add)
    + ([.installer.files[] | select(.selected) | .bytes] | add)' <<<"$output"
  [ "$(jq .totalBytes <<<"$output")" -ge $((112 * 1024)) ]
  [ "$(tree)" = "$before" ]

  run --separate-stderr molarchy check
  [[ $output == *"You can free"* && $output == *"Nothing was changed"* ]]
  [ "$(tree)" = "$before" ]
}

@test "check --yes runs each command with its defaults" {
  mkfile "$HOME/.cache/thumbnails/a.png" 16
  mkfile "$HOME/Projects/old/package.json" 1
  mkfile "$HOME/Projects/old/node_modules/x" 64
  find "$HOME/Projects" -exec touch -d '60 days ago' {} +
  export MOLARCHY_VM_DIR=$SYS/vm
  mkdir -p "$SYS/vm"
  run molarchy check --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.cache/thumbnails" ]
  [ ! -e "$HOME/Projects/old/node_modules" ]
  [ -f "$HOME/Projects/old/package.json" ]
  grep -qx 'fc-cache -f' "$STUB_LOG"
}
