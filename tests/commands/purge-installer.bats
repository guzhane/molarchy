#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers
  setup_env
  P=$HOME/Projects

  # old-app: idle node project with a node_modules and a dist.
  mkfile "$P/old-app/package.json" 1
  mkfile "$P/old-app/node_modules/dep/index.js" 64
  mkfile "$P/old-app/dist/app.js" 16
  # rusty: idle cargo project.
  mkfile "$P/rusty/Cargo.toml" 1
  mkfile "$P/rusty/target/debug/rusty" 128
  # fresh: active project.
  mkfile "$P/fresh/package.json" 1
  mkfile "$P/fresh/node_modules/dep/index.js" 32
  # Not artifacts: target without Cargo.toml, build without a build file.
  mkfile "$P/docs/target/page.html" 8
  mkfile "$P/docs/build/out.html" 8

  find "$P" -exec touch -d '30 days ago' {} +
  touch "$P/fresh/package.json"
}

purge_json() { molarchy purge --dry-run --json 2>/dev/null; }
artifacts() { purge_json | jq -r --arg p "$P/" '[.projects[].artifacts[].path | sub("^" + $p; "")] | sort | join(",")'; }

@test "purge finds artifacts only where their marker file exists" {
  [ "$(artifacts)" = "fresh/node_modules,old-app/dist,old-app/node_modules,rusty/target" ]
}

@test "purge never descends into node_modules" {
  mkfile "$P/old-app/node_modules/dep/node_modules/x.js" 4
  mkfile "$P/old-app/node_modules/dep/dist/x.js" 4
  [ "$(artifacts)" = "fresh/node_modules,old-app/dist,old-app/node_modules,rusty/target" ]
}

@test "idle projects are ticked, active ones are not" {
  out=$(purge_json)
  [ "$(jq -r --arg p "$P/fresh" '.projects[] | select(.path == $p) | .artifacts[0].selected' <<<"$out")" = false ]
  [ "$(jq -r --arg p "$P/rusty" '.projects[] | select(.path == $p) | .artifacts[0].selected' <<<"$out")" = true ]
}

@test "one line per project, idle projects first, then active ones" {
  # fresh is made the biggest: it must still come after the idle projects.
  mkfile "$P/fresh/node_modules/big.bin" 512
  touch "$P/fresh/package.json"
  [ "$(purge_json | jq -r --arg p "$P/" '[.projects[].path | sub("^" + $p; "")] | join(",")')" = "rusty,old-app,fresh" ]

  run --separate-stderr molarchy purge --dry-run
  rows=$(grep -E '~/Projects/' <<<"$output")
  [ "$(wc -l <<<"$rows")" -eq 3 ]
  [[ $(sed -n 1p <<<"$rows") == *"~/Projects/rusty  (target)" ]]
  [[ $(sed -n 2p <<<"$rows") == *"~/Projects/old-app  (2 folders: node_modules, dist)" ]]
  [[ $(sed -n 3p <<<"$rows") == *"~/Projects/fresh  (node_modules)" ]]
  [[ $output == *"in 3 projects (4 folders)"*"in 2 idle for 7+ days"* ]]
}

@test "--yes purges idle projects only" {
  molarchy purge --yes >/dev/null
  [ ! -e "$P/old-app/node_modules" ]
  [ ! -e "$P/rusty/target" ]
  [ -d "$P/fresh/node_modules" ]
  [ -f "$P/old-app/package.json" ]
  [ -f "$P/docs/target/page.html" ]
}

@test "--all includes active projects" {
  molarchy purge --yes --all >/dev/null
  [ ! -e "$P/fresh/node_modules" ]
}

@test "git-tracked artifacts and nested repos are protected" {
  git -C "$P/old-app" init -q
  git -C "$P/old-app" add dist/app.js package.json
  git -C "$P/old-app" -c user.email=t@t -c user.name=t commit -qm init
  mkdir -p "$P/rusty/target/vendored/.git"
  find "$P" -exec touch -d '30 days ago' {} +
  [ "$(artifacts)" = "fresh/node_modules,old-app/node_modules" ]
}

@test "in a git repo, build and dist count only when git ignores them" {
  mkfile "$P/site/package.json" 1
  mkfile "$P/site/build/deploy.sh" 4
  mkfile "$P/site/dist/bundle.js" 4
  mkfile "$P/site/node_modules/x" 4
  git -C "$P/site" init -q
  printf 'dist/\n' >"$P/site/.gitignore"
  find "$P/site" -exec touch -d '30 days ago' {} +
  # build/ is untracked and not ignored: somebody's work. node_modules is
  # never ambiguous.
  [[ ",$(artifacts)," == *",site/dist,"* ]]
  [[ ",$(artifacts)," == *",site/node_modules,"* ]]
  [[ ",$(artifacts)," != *",site/build,"* ]]
}

@test "a monorepo is one project, judged by its last commit" {
  mkfile "$P/mono/package.json" 1
  mkfile "$P/mono/packages/a/package.json" 1
  mkfile "$P/mono/packages/a/node_modules/x" 8
  find "$P/mono" -exec touch -d '30 days ago' {} +
  git -C "$P/mono" init -q
  git -C "$P/mono" add package.json
  git -C "$P/mono" -c user.email=t@t -c user.name=t commit -qm now
  out=$(purge_json)
  [ "$(jq -r --arg p "$P/mono" '.projects[] | select(.path == $p) | .idleDays' <<<"$out")" = 0 ]
}

@test "purge without a terminal and without --yes deletes nothing" {
  before=$(tree)
  run --separate-stderr molarchy purge
  [ "$status" -eq 0 ]
  [[ $stderr == *"nothing was purged"* ]]
  [ "$(tree)" = "$before" ]
}

@test "explicit paths override the defaults" {
  mkfile "$HOME/elsewhere/app/package.json" 1
  mkfile "$HOME/elsewhere/app/node_modules/x" 8
  out=$(molarchy purge "$HOME/elsewhere" --dry-run --json)
  [ "$(jq -r '[.projects[].path] | join(",")' <<<"$out")" = "$HOME/elsewhere/app" ]
}

@test "installer finds old installers and leaves documents and new files" {
  D=$HOME/Downloads
  mkfile "$D/archlinux.iso" 64
  mkfile "$D/Tool-1.2.AppImage" 32
  mkfile "$D/foo-setup-linux-x64.zip" 16
  mkfile "$D/holiday-photos.zip" 16
  mkfile "$D/report.pdf" 8
  mkfile "$D/new.iso" 8
  touch -d '40 days ago' "$D"/*
  touch -d '20 days ago' "$D/Tool-1.2.AppImage"
  touch "$D/new.iso"

  out=$(molarchy installer --dry-run --json)
  [ "$(jq -r '[.files[].path | sub(".*/"; "")] | sort | join(",")' <<<"$out")" = \
    "Tool-1.2.AppImage,archlinux.iso,foo-setup-linux-x64.zip" ]

  molarchy installer --yes >/dev/null
  [ ! -e "$D/archlinux.iso" ]
  [ ! -e "$D/foo-setup-linux-x64.zip" ]
  # 20 days old: listed but not ticked, so --yes keeps it.
  [ -f "$D/Tool-1.2.AppImage" ]
  [ -f "$D/holiday-photos.zip" ]
  [ -f "$D/report.pdf" ]
}
