# Molarchy specification

**Status:** draft for v0.1–v1.0 · **Last updated:** 2026-10-22

This is the implementation contract. [DESIGN.md](DESIGN.md) covers what and
why; this document covers exactly how: interfaces, file formats, schemas,
category behaviour, safety rules and required tests. Where the two disagree,
this file wins and DESIGN.md gets updated.

The key words MUST, MUST NOT, SHOULD and MAY are used as in RFC 2119.

---

## 1. Requirements and conventions

| | |
|---|---|
| Target OS | Arch Linux and derivatives that use pacman (Omarchy, EndeavourOS, CachyOS, ...) |
| Shell | bash ≥ 5.1. Scripts start `#!/usr/bin/env bash` and `set -Eeuo pipefail` |
| Hard deps | `bash`, `coreutils`, `findutils`, `gawk`, `sed`, `grep`, `jq`, `gum`, `pacman`, `glib2` (for `gio trash`) |
| Optional deps | `pacman-contrib` (paccache), `yay`/`paru`, `flatpak`, `docker`, `snapper`, `btrfs-progs`, `smartmontools`, `polkit` |
| Network | MUST NOT make network requests, except `molarchy update` |
| Locale | Every external command whose output is parsed MUST run with `LC_ALL=C` |
| Lint | `shellcheck -x` clean, `shfmt -i 2 -ci` formatted |
| Units | Internally always bytes (integers). Shown in IEC units (`KiB`, `MiB`, `GiB`) with one decimal |

A missing optional dependency MUST NOT be an error. The affected category
reports `status: "unavailable"` with a reason.

## 2. Files and paths

### 2.1 Installed layout (AUR package)

```
/usr/bin/molarchy                         CLI entry point
/usr/lib/molarchy/lib/*.sh                shared bash libraries
/usr/lib/molarchy/categories/*.sh         clean categories
/usr/lib/molarchy/commands/*.sh           subcommands
/usr/lib/molarchy/lib/molarchy-root       root helper (see §6.4)
/usr/lib/molarchy/lib/leftovers-keep.txt  names never treated as leftovers (§7.6)
/usr/lib/molarchy/molarchy-analyze        Go binary
/usr/lib/molarchy/molarchy-status         Go binary
/usr/share/polkit-1/actions/org.molarchy.root.policy
/usr/share/fish/vendor_completions.d/molarchy.fish
/usr/share/bash-completion/completions/molarchy
/usr/share/zsh/site-functions/_molarchy
/usr/share/licenses/molarchy/LICENSE
```

A dev checkout MUST also run directly from the repo (`./cli/molarchy`). Paths
resolve relative to the entry point, overridable with `MOLARCHY_LIB_DIR`.

### 2.2 User paths (XDG, honouring `$XDG_*_HOME`)

| Path | Purpose |
|---|---|
| `~/.config/molarchy/config` | Settings (§3) |
| `~/.config/molarchy/whitelist` | Protected paths (§4) |
| `~/.config/molarchy/purge_paths` | Purge scan roots, one per line |
| `~/.cache/molarchy/scan.json` | Last scan result (§8.1), read by the plugin |
| `~/.cache/molarchy/scan.lock` | flock while a scan or clean runs |
| `~/.local/state/molarchy/operations.log` | Audit log, JSON Lines (§8.3) |

Molarchy MUST exclude its own directories from every category.

## 3. Configuration

`~/.config/molarchy/config` is `key = value`, one per line. `#` starts a
comment. It is **parsed, never sourced**. Unknown keys produce a warning and
are otherwise ignored. Invalid values are an error (exit 2) naming the line.

| Key | Type | Default | Used by |
|---|---|---|---|
| `pacman_keep` | int ≥ 0 | `1` | pacman |
| `pacman_uninstalled_keep` | int ≥ 0 | `0` | pacman |
| `journal_max` | size (`200M`) | `200M` | journal |
| `snapshot_keep` | int ≥ 1 | `2` | snapshots |
| `tmp_age_days` | int ≥ 1 | `10` | tmp |
| `leftover_age_days` | int ≥ 0 | `30` | leftovers |
| `purge_idle_days` | int ≥ 0 | `7` | purge |
| `installer_age_days` | int ≥ 0 | `14` | installer |
| `exclude_categories` | comma list of ids | empty | clean, scan |
| `color` | `auto`/`always`/`never` | `auto` | all |

Environment variables override the file: `MOLARCHY_<KEY_UPPER>`, for example
`MOLARCHY_JOURNAL_MAX=500M`.

## 4. Whitelist

- One entry per line. `#` comments and blank lines are ignored.
- Entries are absolute paths, `~`-prefixed paths or globs (`*`, `?`, `**`).
- A path is **protected** if it, or any ancestor, matches an entry. Anything
  containing a protected path is shrunk around it, never deleted whole.
- `molarchy clean --whitelist` opens the file in `$EDITOR`. `--whitelist add
  <path>` and `--whitelist rm <path>` edit it in place.
- **Fail closed:** if the file exists but cannot be read or parsed, `clean`,
  `purge`, `installer` and `optimize` MUST exit 10 before doing anything.

## 5. CLI

### 5.1 Synopsis

```
molarchy [global flags] [command] [command flags] [args]

Commands:
  (none)       interactive menu
  check        dry-run clean, purge, installer and optimize; one report; pick what to run
  clean        scan and clean categories
  scan         scan only; writes scan.json
  purge        remove project build artifacts
  installer    remove leftover installer files
  uninstall    remove an app and its leftovers
  optimize     run maintenance tasks
  analyze      disk explorer (TUI / JSON)
  status       system dashboard (TUI / JSON)
  history      show the audit log
  completion   print shell completion script
  update       update molarchy
  remove       uninstall molarchy
  version      print version
  trash-path   internal: how analyze deletes (safe_trash + whitelist + oplog)
```

### 5.2 Global flags

| Flag | Meaning |
|---|---|
| `-n`, `--dry-run` | Do everything except change the system. Logs nothing |
| `-y`, `--yes` | Assume yes to every selection and prompt |
| `--json` | Machine output on stdout. Human output and prompts are suppressed. Implies non-interactive |
| `--debug` | Trace to stderr (`set -x`-style, with category tags) |
| `-q`, `--quiet` | Errors only |
| `--no-color` | Same as `NO_COLOR=1` |
| `-h`, `--help` | Help for the command |

### 5.3 Interactivity rules

1. A run is **interactive** only when stdin and stdout are TTYs and neither
   `--json` nor `--yes` is set.
2. A non-interactive destructive command without `--yes` MUST behave like
   `--dry-run` and say so on stderr.
3. `--json` together with `--yes` performs the action and prints the result
   JSON.

### 5.4 Exit codes

| Code | Meaning |
|---|---|
| 0 | Success (including "nothing to do") |
| 1 | Unexpected error |
| 2 | Usage or config error |
| 3 | Partial failure: some items failed, others succeeded |
| 4 | Cancelled by the user at a prompt |
| 5 | Root required but not granted |
| 10 | Whitelist unreadable (fail-closed) |
| 11 | Another molarchy run holds the lock |
| 130 | Interrupted (SIGINT) |

## 6. Safety layer (`lib/safety.sh`)

All deletion MUST go through `safe_remove` or `safe_trash`. Direct `rm` in a
category or command is a lint failure (enforced by a test that greps for it).

### 6.1 `safe_remove <path>` / `safe_trash <path>`

Before acting, both MUST check the following. They refuse (return 1, log
`skipped` with a reason) if any check fails:

1. The path is absolute, normalised (`realpath -s`), and contains no `..` and
   no newline.
2. The path is not `/`, `$HOME`, or a direct child of `/`.
3. The path is not under `/usr`, `/etc`, `/boot`, `/efi`, `/opt`, `/srv`,
   `/proc`, `/sys` or `/dev`. Exception: paths that a root-category definition
   explicitly allows (§6.4).
4. The path is not whitelisted (§4).
5. The path is not owned by a package (`pacman -Qo`). This is checked for files
   outside `$HOME` and `/var/tmp` only, for speed.
6. If the path is a symlink, the link is removed and never followed. Directory
   walks use `find -P` and never cross filesystems (`-xdev`).
7. For user-scope deletes, the path is owned by the invoking user.

`safe_remove` deletes permanently. `safe_trash` uses `gio trash` and fails
(rather than falling back to deletion) if no trash is available.

### 6.2 Deletion modes

| Mode | Used for |
|---|---|
| Permanent | Caches, logs, build artifacts, package cache, temp files, installer files |
| Trash | App leftovers, uninstall leftovers, anything deleted from `analyze` |

### 6.3 Locking

`clean`, `scan`, `purge`, `installer`, `uninstall` and `optimize` take
`flock -n` on `scan.lock`. If the lock is held, exit 11 (the plugin uses this
to show "busy"). On a terminal, every command except `scan` first waits up to
30 s for the holder, which is usually the rescan that follows a clean
(`MOLARCHY_LOCK_WAIT` sets the seconds; `0` never waits).

### 6.4 Root helper

Root work never runs arbitrary paths. `/usr/lib/molarchy/lib/molarchy-root` is a
small fixed script that accepts **only** an action id and validated numeric or
size arguments:

```
molarchy-root pacman-prune <keep> <uninstalled_keep>
molarchy-root orphans-remove <pkg>...          (each validated against pacman -Qtdq)
molarchy-root journal-vacuum <size>
molarchy-root coredumps-clear
molarchy-root tmp-clear <age_days>
molarchy-root snapshots-prune <config> <keep>
molarchy-root optimize <trim|memory|smart|btrfs-scrub|btrfs-balance|pacman-lock>
```

- The CLI invokes it with `sudo`. With `MOLARCHY_ROOT_VIA=pkexec` (set by the
  plugin, which has no terminal to prompt on) it uses `pkexec` instead.
- The polkit policy `org.molarchy.root` uses `auth_admin_keep`.
- The helper re-validates every argument. It MUST NOT read the user's config
  or whitelist, since everything it needs comes from arguments.
- Each action prints one JSON result line on stdout:
  `{"action","ok","bytesFreed","error"}`.

## 7. Clean categories

### 7.1 Contract

Each `categories/<id>.sh` file is sourced into a subshell and MUST define:

```bash
CATEGORY_ID=journal                    # matches file name, [a-z-]+
CATEGORY_LABEL="Systemd journal"
CATEGORY_GROUP=system                  # system | developer | desktop
CATEGORY_ROOT=1                        # 1 if clean needs root
CATEGORY_DEFAULT_SELECTED=1            # ticked in the checklist by default
CATEGORY_ORDER=40                      # display order
CATEGORY_REVIEW=0                      # 1: pick individual items before cleaning
CATEGORY_REVIEW_SELECTED=1             # items ticked by default in that review

category_detect()  # return 0 = applies; 1 = unavailable (set REASON)
category_scan()    # fill BYTES (int), NOTE (string), ITEMS (array of "bytes<TAB>path<TAB>label"),
                   # or set REASON; set UNSIZED=1 when items exist but can't be sized
category_clean()   # perform; honour DRY_RUN; set BYTES_FREED; return 0 / 1 / 3
```

Item paths MAY be placeholders (`pkg:libfoo`, `docker:images`, `snapper:root`)
when the category sets `BYTES_FREED` itself. Root categories call
`root_run <action> [args]`, which adds the helper's `bytesFreed`. After a
review, the runner gets the picked item paths in `MOLARCHY_SELECTION`
(newline separated) and drops every other item before `category_clean`.

Rules:

- `category_scan` MUST be read-only and SHOULD finish within 10 s. The runner
  kills it after 30 s and reports `status: "timeout"`.
- `category_clean` MUST NOT clean anything that `category_scan` did not
  report, except where the category is tool-driven (for example
  `docker system prune`). Those MUST say so in `NOTE`.
- `BYTES` is the honest reclaimable estimate. When only an upper bound is
  known, `NOTE` MUST start with `up to`.
- Categories are independent. One category failing MUST NOT stop the others
  (overall exit 3).

### 7.2 Status values

`ok` (something to clean) · `empty` (applies, nothing to clean) ·
`unavailable` (tool or path missing, with a reason) · `skipped` (excluded by
config or whitelist) · `timeout` · `error` (with a reason)

### 7.3 Catalogue

Defaults: user-scope unless marked root. "Ticked" = `CATEGORY_DEFAULT_SELECTED`.

| # | id | Group | Root | Ticked | Detect | Scan | Clean |
|---|---|---|---|---|---|---|---|
| 1 | `pacman` | system | ✔ | ✔ | `paccache` exists | `paccache -d -k$pacman_keep` + `-d -u -k$pacman_uninstalled_keep`, parse "disk space saved" | `molarchy-root pacman-prune` |
| 2 | `orphans` | system | ✔ | ✔ | always | `pacman -Qtdq`, sum `Installed Size` | `molarchy-root orphans-remove`. The list is shown before confirmation |
| 3 | `journal` | system | ✔ | ✔ | `journalctl` | `--disk-usage` minus `journal_max`, floor 0 | `molarchy-root journal-vacuum` |
| 4 | `coredumps` | system | ✔ | ✔ | dir exists | size of `/var/lib/systemd/coredump` | `molarchy-root coredumps-clear` |
| 5 | `tmp` | system | ✔ | ✔ | `/var/tmp` exists | regular files in `/var/tmp` neither accessed nor modified for `tmp_age_days`, excluding `systemd-private-*`. Only files the user can see are counted | `molarchy-root tmp-clear` |
| 6 | `snapshots` | system | ✔ | ✘ | snapper with ≥ 1 config in `/etc/conf.d/snapper` | snapper refuses unprivileged users, so the scan reads each config's `NUMBER_LIMIT`: above `snapshot_keep` means `UNSIZED` with `NOTE="size unknown"` | `molarchy-root snapshots-prune` lists `number`-cleanup snapshots as root and deletes the oldest beyond `snapshot_keep`, never #0, the default or the active one |
| 7 | `aur` | developer | | ✔ | yay or paru cache dir exists | sizes of `~/.cache/yay/*`, `~/.cache/paru/clone/*` | `safe_remove` each |
| 8 | `dev-caches` | developer | | ✔ | any known cache dir exists | see §7.4 | per tool, see §7.4 |
| 9 | `browser-binaries` | developer | | ✔ | dir exists | `~/.cache/ms-playwright`, `~/.cache/puppeteer` | `safe_remove` |
| 10 | `docker` | developer | | ✔ | `docker info` succeeds within 5 s | sizes of dangling images (`docker images -f dangling=true`), plus the build cache's reclaimable figure from `docker system df`. Tagged images no container uses are **not** counted: `image prune` leaves them. **Never containers or volumes**. NOTE `up to` | `docker image prune -f`, `docker builder prune -f`. `bytesFreed` is prune's own total, or the drop in `docker system df` size when that total is zero or unreadable |
| 11 | `docker-containers` | developer | | ✘ | `docker info` succeeds within 5 s | stopped containers (`exited`, `created`, `dead`) whose writable layer has any size, one item each. Per-item review | `docker container rm` each picked container, never `-f`, so one started since the scan is refused. **Never volumes** |
| 12 | `browsers` | desktop | | ✔ | any known cache dir exists | §7.5. Skips a browser while its process is running (NOTE names it) | `safe_remove` the cache dirs of browsers that aren't running |
| 13 | `app-caches` | desktop | | ✔ | always | `~/.cache/thumbnails`, `~/.cache/mesa_shader_cache*`, `~/.cache/qtshadercache*`, `~/.cache/nvidia/GLCache`, `~/.cache/fontconfig` | `safe_remove` contents |
| 14 | `flatpak` | desktop | | ✔ | `flatpak` | flatpak has no dry run for `--unused`, so estimate read-only: runtimes no app uses, where an extension (`X.GL.default`, `X.Locale`) counts as used when `X` is. `NOTE` starts with `about` | `flatpak uninstall --unused -y --noninteractive` decides for real |
| 15 | `trash` | desktop | | ✔ | trash dir non-empty | `~/.local/share/Trash/{files,info}` and `$mount/.Trash-$UID` | `gio trash --empty` |
| 16 | `leftovers` | desktop | | ✘ | always | §7.6 | `safe_trash` each |

### 7.4 Dev caches

Each entry is `name | path | clean method`. The clean method is the tool's own
command when the tool is installed (it knows about locks), otherwise
`safe_remove` of the path.

| Tool | Path | Clean |
|---|---|---|
| npm | `~/.npm/_cacache` | `npm cache clean --force` |
| pnpm | `~/.cache/pnpm` (metadata) | `safe_remove`. The content store is excluded: `pnpm store prune` frees an unmeasurable subset, so it waits for `--deep` |
| yarn | `~/.cache/yarn` | `yarn cache clean` |
| bun | `~/.bun/install/cache`, `~/.cache/bun` | `bun pm cache rm` |
| uv | `$UV_CACHE_DIR`, else `~/.cache/uv` | `uv cache clean` |
| pip | `~/.cache/pip` | `pip cache purge` |
| go | `$GOCACHE`, else `~/.cache/go-build` | `go clean -cache` (the module cache waits for `--deep`) |
| cargo | `~/.cargo/registry/cache`, `~/.cargo/git/db` | `safe_remove` |
| gradle | `~/.gradle/caches` | `safe_remove` (skipped if a gradle daemon is running) |
| maven | `~/.m2/repository` | **report only** (often holds non-reproducible artifacts) |
| node-gyp | `~/.cache/node-gyp` | `safe_remove` |
| typescript | `~/.cache/typescript` | `safe_remove` |
| deno | `~/.cache/deno` | `safe_remove` |
| composer | `~/.cache/composer` | `composer clear-cache` |
| mise | `~/.cache/mise` | `mise cache clear` |
| huggingface | `$HF_HOME`, else `~/.cache/huggingface` | **report only**: models are expensive to fetch again |

Paths come from the environment and each tool's documented default. A scan
never runs the tools themselves: `go env` alone writes files, and a scan MUST
be read-only.

`NOTE` lists the three largest contributors, for example `npm, pnpm, uv`.
`--json` includes a per-tool breakdown in `items`. Report-only tools are not
items and not part of `bytes`; their sizes are appended to `NOTE`, for example
`npm, pnpm, uv; kept: maven 1.2 GiB`.

### 7.5 Browsers

| Browser | Process match | Cache dirs |
|---|---|---|
| Chromium | `chromium` | `~/.cache/chromium` |
| Chrome | `chrome` | `~/.cache/google-chrome*` |
| Brave | `brave` | `~/.cache/BraveSoftware` |
| Vivaldi | `vivaldi-bin` | `~/.cache/vivaldi` |
| Helium | `helium` | `~/.cache/net.imput.helium` |
| Edge | `msedge` | `~/.cache/microsoft-edge*` |
| Firefox | `firefox` | `~/.cache/mozilla/firefox/*/cache2` |
| Zen | `zen` | `~/.cache/zen/*/cache2` |

Only cache directories are touched. Profiles, cookies and history live under
`~/.config` and `~/.mozilla` and MUST NOT be touched. Process matching uses
`pgrep -u $UID -x`.

### 7.6 App leftovers

A candidate is a direct child `X` of `~/.config`, `~/.local/share` or
`~/.cache` where **all** of the following hold:

1. `X` matches no installed **name signal** (case-insensitive, after stripping
   `-bin`, `-git` and the reverse-DNS prefix). Name signals are:
   - pacman package names, and binary names under `/usr/bin` and `/usr/local/bin`
   - `.desktop` file ids and their `StartupWMClass` (in `/usr/share/applications`, `~/.local/share/applications`, flatpak exports)
   - flatpak app ids, and the last component of each id
   - mise/asdf tool names, and npm/pnpm/bun global package names
2. `X` is not on the built-in **keep list** (`lib/leftovers-keep.txt`), which
   holds shared or system names: `systemd`, `pulse`, `dconf`, `gtk-*`, `fontconfig`, `mime*`, `applications`, `icons`, `fonts`, `themes`, `Trash`, `keyrings`, `recently-used.xbel`, `user-dirs.*`, `omarchy`, `hypr`, `waybar`, `mako`, `uwsm`, `xdg-*`, `nvim`, `git`, `gh`, `fish`, `bash`, `zsh`, `ssh`, `gnupg`, `pki`, `containers`, `flatpak`, `molarchy`, ...
3. Nothing inside it was modified in the last `leftover_age_days` days.
4. It is not a symlink, and not whitelisted.

Leftovers default to **unticked**, are trashed rather than deleted, and the
interactive checklist shows each path. In the panel the category shows "Review
in terminal" instead of a Clean button.

## 8. Data formats

All JSON objects carry `"schema": 1`. Field names are camelCase.

### 8.1 Scan result (`molarchy scan --json`, `clean --dry-run --json`, `scan.json`)

```json
{
  "schema": 1,
  "version": "0.1.0",
  "generatedAt": "2026-10-22T18:40:00Z",
  "durationMs": 4210,
  "host": "archbox",
  "omarchy": true,
  "totalBytes": 16324567040,
  "categories": [
    {
      "id": "dev-caches",
      "label": "Dev tool caches",
      "group": "developer",
      "status": "ok",
      "bytes": 4402341888,
      "note": "npm, pnpm, uv",
      "needsRoot": false,
      "defaultSelected": true,
      "reason": null,
      "items": [{ "path": "/home/u/.npm/_cacache", "bytes": 212860928, "label": "npm" }]
    }
  ]
}
```

`totalBytes` sums the `ok` categories. `items` MAY be omitted unless
`--verbose` is set. `scan.json` MUST be written atomically (temp file plus
`mv`) with mode `0600`.

### 8.2 Clean result (`clean --yes --json`)

Same envelope with `"mode": "clean"`, plus `diskFreeBefore`, `diskFreeAfter`,
`freedBytes`. Each category gains `result: "cleaned" | "failed" | "skipped"`
and `bytesFreed`.

### 8.3 Operations log

`operations.log` is JSON Lines, appended (`>>`) under the lock, and rotated at
5 MiB (keeping `operations.log.1`).

```json
{"ts":"2026-10-22T18:41:03Z","run":"8f3c…","cmd":"clean","category":"dev-caches","action":"remove","target":"/home/u/.cache/pnpm","bytes":31457280,"result":"ok"}
```

`action` is `remove` | `trash` | `exec` | `root`. `result` is `ok` |
`failed` | `skipped`, with `reason` when it isn't `ok`.
`MOLARCHY_NO_OPLOG=1` disables logging. Dry runs never log.

## 9. Commands

### 9.1 `clean`

```
molarchy clean [-n] [-y] [--json] [--only id,…] [--except id,…] [--verbose] [--whitelist [add|rm <path>]]
```

1. Take the lock, load the config and whitelist (fail closed).
2. Scan all categories in parallel (at most `nproc` jobs), showing a spinner.
3. Print the table, grouped System / Developer / Desktop. Rows whose status is
   `empty` or `unavailable` appear only with `--verbose`.
4. With `--dry-run`, stop here.
5. Interactive: a `gum choose` checklist (`lib/pick.sh`: `x` ticks, `a` all,
   enter confirms) over the `ok` categories, ticked by
   `defaultSelected`. Categories marked for per-item review (`orphans`,
   `docker-containers`, `leftovers`) then show a second checklist of their
   items.
6. If any selected category needs root, run `sudo -v` once. A refusal skips
   those categories (exit 5 if nothing else ran).
7. Clean in display order and print `✓ label  freed`. Failures print `✗` with
   the reason.
8. Print the total freed: the sum of each category's `bytesFreed`, which is
   measured by re-sizing its items after cleaning, or taken from the tool's
   own report (docker). `df` free space before and after goes into the JSON
   as `diskFreeBefore`/`diskFreeAfter` but isn't used for the headline,
   because other processes write to the disk too. Then rescan in the
   background to refresh `scan.json`, and exit 0 or 3.

### 9.2 `scan`

`molarchy scan [--json] [--quiet]` runs steps 1–3 of `clean` and always writes
`scan.json`. The plugin and timers use this. It never needs root: root
categories are sized from data a user can read, and anything unreadable is
reported with `NOTE="needs root to size"`.

### 9.3 `purge`

```
molarchy purge [paths…] [-n] [-y] [--json] [--days N] [--paths] [--all]
```

- Roots: positional paths, else `purge_paths`, else `~/Projects ~/GitHub ~/dev
  ~/Work ~/code ~/src` (those that exist). `--paths` edits `purge_paths`.
- Artifact names: `node_modules`, `target` (needs `Cargo.toml`), `.venv`/`venv`
  (needs `pyproject.toml`, `requirements*.txt` or `setup.py`), `build` and
  `dist` (need `package.json`, `pyproject.toml`, `build.gradle*`, `CMakeLists.txt`
  or `meson.build` next to them), `.next`, `.nuxt`, `.svelte-kit`, `.turbo`,
  `.parcel-cache`, `.angular`, `.gradle`, `.dart_tool`, `.pytest_cache`,
  `.mypy_cache`, `.ruff_cache`, `zig-cache`, `.zig-cache`. (`__pycache__` is
  left out: hundreds of tiny entries for almost no space.)
- Walk: `find -P -xdev`, pruned at each artifact (no descent into
  `node_modules`), skipping hidden dirs other than the artifact names.
- Protection. An artifact is **excluded** if:
  - it contains a git-tracked file (`git ls-files --error-unmatch` on the dir), or
  - it is a `build`, `dist`, `target`, `.venv` or `venv` inside a git
    repository that git does not ignore (`git check-ignore`): an untracked,
    unignored folder with such a name is uncommitted work, not build output, or
  - it contains a nested `.git`, or
  - it or its project contains a deploy key (`*.pem`, `id_*`, `*.key`) inside the artifact, or
  - it's whitelisted.
- Project: the git repository containing the artifact (`git rev-parse
  --show-toplevel`), so a monorepo is one project; otherwise the artifact's
  parent folder.
- Idle: the later of the last commit and the newest mtime among the project's
  files (excluding artifact dirs and `.git`, at most 3 levels deep). Projects
  active within `purge_idle_days` are listed but unticked (`--all` ticks them
  too).
- Output is one line per project: total size, idle days, project path and the
  artifact kinds found (`3 folders: node_modules, dist`). Idle projects come
  first, biggest first, then the active ones, dimmed. The checklist picks
  whole projects; `--json` still lists every artifact.
- Deletion is permanent via `safe_remove`. `--json` returns
  `{projects:[{path, idleDays, artifacts:[{path, kind, bytes, selected}]}]}`.

### 9.4 `installer`

Scans `~/Downloads`, `~/Desktop` and `$XDG_DOWNLOAD_DIR` (two levels deep;
AUR helper caches belong to the `aur` category) for files older than
`installer_age_days` matching `*.iso`, `*.img` (> 100 MiB), `*.AppImage`,
`*.pkg.tar.zst`, `*.pkg.tar.xz`, `*.deb`, `*.rpm`, `*.flatpakref`,
`*.flatpak`, `*.run`, and archives (`*.zip`, `*.tar.*`) whose name contains
`setup`, `install` or `linux-x64`/`linux-amd64`. Each item is listed with its
size, age and source dir. Items are ticked if they are older than 30 days.
Deletion is permanent.

### 9.5 `uninstall`

```
molarchy uninstall [<app>…] [-n] [-y] [--with-data] [--permanent] [--list [--json]]
```

- **Resolution:** `<app>` is matched against pacman packages, flatpak app ids,
  `.desktop` ids and Omarchy web apps and TUIs (`~/.local/share/applications`
  entries created by `omarchy-webapp-install` / `omarchy-tui-install`). With
  no argument, an interactive fuzzy picker (`gum filter`) over everything
  installed.
- **Removal:**
  - pacman: `sudo pacman -Rns <pkg>`, showing what else gets removed.
  - flatpak: `flatpak uninstall <id>`.
  - Omarchy web app or TUI: the matching `omarchy-*-remove` command when
    available, otherwise remove the `.desktop` file and icon.
- **Leftover discovery:** using the same name signals as §7.6, restricted to
  this app's signals, it scans `~/.config`, `~/.local/share`, `~/.cache`,
  `~/.local/state`, `~/.var/app/<id>` (flatpak),
  `~/.config/autostart/*.desktop` and `~/.local/share/applications/*.desktop`.
  Each candidate is classified as:
  - `cache`: under `~/.cache`. Selected by default.
  - `config` or `data`: under `~/.config`, `~/.local/share` or `~/.local/state`. Selected only with `--with-data`, or by ticking them in the checklist.
  - `launcher`: `.desktop` and autostart files. Selected by default.
- Paths still referenced by another installed package's name signals are
  dropped.
- **Rc-file references:** grep `~/.bashrc`, `~/.zshrc`,
  `~/.config/fish/**/*.fish`, `~/.config/hypr/**/*.conf` and `~/.profile` for
  the app's binary names. Matches are printed as `file:line`, never edited.
- Leftovers go to Trash (`--permanent` deletes them instead), and only after
  the app itself was removed. A pacman package that another package requires
  is refused before anything is touched (exit 1).
- `--list --json` → `[{id, name, source: "pacman"|"flatpak"|"webapp"|"tui", sizeBytes}]`.

### 9.6 `optimize`

`molarchy optimize [-n] [-y] [--only id,…] [--json]`. Each task has
`detect` / `run` / `reason`. Tasks run sequentially, and every one prints
`done`, `skipped (reason)` or `failed (reason)`. Root is asked for only when
a task that needs it is reached; a refusal skips those tasks. On a terminal
the applicable tasks are first offered as a checklist, each with a line saying
what it does (also shown by `--list`), all ticked. `--yes` accepts
the scrub and stale-lock offers but never starts a balance. `--json` returns
`{schema, mode: "optimize", tasks: [{id, label, description, needsRoot, result, detail, reason}]}`
with `result` one of `done`, `skipped`, `failed`, `would-run`.

| id | Root | Detect | Action |
|---|---|---|---|
| `trim` | ✔ | an SSD (`lsblk -d -o ROTA` = 0) and `fstrim.timer` not active | `fstrim -av` |
| `memory` | ✔ | `/proc/meminfo` | `sync`, drop the page cache (`drop_caches` = 3), compact memory. Reports how much more is available |
| `btrfs-scrub` | | btrfs root | report the last scrub date. If > 30 days or never, offer `btrfs scrub start` (root) |
| `btrfs-alloc` | | btrfs root | report if metadata use > 90% or unallocated < 5%. Offer `btrfs balance start -dusage=50` (root, confirm separately) |
| `dns-flush` | | `resolvectl` | `resolvectl flush-caches` |
| `font-cache` | | `fc-cache` | `fc-cache -f` |
| `desktop-db` | | `update-desktop-database` | run on `~/.local/share/applications` |
| `icon-cache` | | `gtk-update-icon-cache` | run on user icon theme dirs that have an `index.theme` |
| `mime-db` | | `update-mime-database` | run on `~/.local/share/mime` |
| `failed-units` | | `systemctl` | report `systemctl --failed` and `--user --failed`. Report only |
| `smart` | ✔ | `smartctl` | `smartctl -H` for each disk. Report only |
| `docker` | | `docker info` succeeds within 5 s | report what `clean --only docker` could prune (sized by that category's own scan), and count stopped containers and unused volumes. Report only; volumes are never removed |
| `pacman-db` | | always | report `.pacnew`/`.pacsave` files (`pacdiff -o`), stale `db.lck` (no pacman running). Report, offer to remove the stale lock (root) |

### 9.7 `analyze` (Go)

```
molarchy analyze [path] [--json] [--depth N] [--all-mounts]
```

- **TUI** (Bubble Tea):
  - Concurrent directory walk (`-xdev` unless `--all-mounts`) with live
    totals. Treemap-free list view sorted by size.
  - Keys: `↑↓`/`jk` move, `→`/`l`/`enter` open, `←`/`h`/`backspace` back,
    `/` filter, `space` mark, `d` trash the marked items (confirm), `o` open in
    file manager (`xdg-open`), `r` rescan, `q` quit.
  - Deletion calls `$MOLARCHY_SELF trash-path <path>` (set by `molarchy
    analyze`), so the Go side never deletes anything itself: the bash safety
    checks, whitelist and audit log apply unchanged (logged as `cmd: analyze`).
    Run directly, without `MOLARCHY_SELF`, the binary refuses to delete.
  - Flags may follow the path (`molarchy analyze ~ --json`), like the rest of
    the CLI.
- **`--json`:** `{schema, root, scanStatus: "complete"|"partial"|"unavailable", totalBytes, children:[{name, bytes, isDir, children?}]}`,
  where `children` goes `--depth` deep (default 2). Unreadable dirs make the
  status `partial` and add `errors:[{path, error}]`.

### 9.8 `status` (Go)

```
molarchy status [--json] [--watch] [--interval 2s]
```

- **Data:**
  - CPU % (total and per core), load average, and temperature (hwmon, if
    available).
  - Memory, swap and zram.
  - Disk usage per mount, and disk I/O rate.
  - Network rx/tx rate per interface.
  - Battery (`/sys/class/power_supply`): %, state and power draw.
  - Uptime, and the top 5 processes by CPU and by memory.
  - A **health score** of 0–100.
- **Health score:** start at 100 and subtract
  - root disk > 90% used: 25, > 80%: 10
  - memory pressure (PSI `some avg60` > 10): 15
  - failed units: 5 each, max 20
  - CPU temp > 90 °C: 15
  - battery health < 70% of design: 10
  - SMART failing: 40
  - reclaimable in `scan.json` > 10 GiB: 5
- **TUI:** a single screen with panels. `c` cycles the per-core view, `q`
  quits.
- **Output:** piped stdout or `--json` prints one JSON object. `--watch`
  streams NDJSON every `--interval`. Status is read-only.
- **JSON shape:** `{schema, generatedAt, host, uptimeSec, health: {score,
  deductions: [{reason, points}]}, cpu: {percent, perCore, load, tempC},
  memory: {totalBytes, usedBytes, availableBytes, swapTotalBytes,
  swapUsedBytes, pressureAvg60}, disks: [{mount, device, fstype, totalBytes,
  usedBytes}], diskIO: {readBytesPerSec, writeBytesPerSec}, network: [{iface,
  rxBytesPerSec, txBytesPerSec}], battery, processes: {byCPU, byMemory},
  failedUnits, reclaimableBytes}`. Values that can't be read are `null`.
- SMART is not in the score: `smartctl -H` needs root, and status never asks
  for it. It belongs to `optimize`.

### 9.9 `history`

`molarchy history [--json] [--since 7d] [--cmd clean]` shows a table grouped by
run (time, command, items, freed) and prints the raw log lines with `--json`.

### 9.10 `completion`, `update`, `remove`, `version`

- `completion <fish|bash|zsh>` prints the script. Packaged builds install them
  automatically.
- `update`:
  - If installed from the AUR, run `yay -S molarchy` or `paru -S molarchy`,
    whichever is present.
  - From a git checkout, `git pull --ff-only`.
  - Otherwise print instructions.
- `remove` removes molarchy's own config, cache and state (with confirmation),
  then prints the package removal command. It never removes the package
  itself.

### 9.11 Interactive menu

`molarchy` with no args on a terminal opens a full-screen menu (plain bash,
no gum) under a MOLARCHY block-letter logo stretched to the terminal width:
Check, Clean, Uninstall, Optimize, Analyze, Status, Purge, Installers and
History, under a header showing the reclaimable total from `scan.json` and its
age. `↑↓`/`jk` move, `Enter` or a digit runs, `U` updates, `Q`/`Esc` quits.
Each command runs on the normal screen so its output stays in the scrollback;
a keypress returns to the menu. Without a terminal it prints the usage.

### 9.12 `check`

`molarchy check [-y] [--json]` runs `clean`, `purge`, `installer` and
`optimize` as `--dry-run --json` child processes and prints one report: the
disk usage, then Clean, Purge, Installers and Optimize sections with a meter per
row and a subtotal per section, under one headline total
of what each command would take with its defaults. On a terminal it then asks
which commands to run; each one still shows its own checklist. `--yes` runs
them all with their defaults. The commands run without their own rescan, and
one rescan follows the last. Without a terminal it only reports. `--json`
returns `{schema, mode: "check", totalBytes, clean, purge, installer, optimize}`.

## 10. Omarchy plugin

### 10.1 Manifest (`manifest.json`, repo root)

```json
{
  "schemaVersion": 1,
  "id": "guzhane.molarchy",
  "name": "Molarchy",
  "version": "0.1.0",
  "author": "guzhane",
  "license": "MIT",
  "description": "See and reclaim disk space from your bar: caches, logs, dev junk, Docker and snapshots.",
  "kinds": ["bar-widget"],
  "entryPoints": { "barWidget": "plugin/Panel.qml" },
  "barWidget": {
    "displayName": "Molarchy",
    "description": "Reclaimable disk space at a glance, with one-click cleaning per category.",
    "category": "System",
    "aliases": ["molarchy", "cleaner", "disk"],
    "allowMultiple": false,
    "defaults": { "scanIntervalHours": 24, "hideBelowMiB": 500, "showSize": true },
    "schema": [
      { "key": "scanIntervalHours", "type": "integer", "label": "Scan interval (hours)", "min": 1, "max": 168, "step": 1, "defaultValue": 24 },
      { "key": "hideBelowMiB", "type": "integer", "label": "Hide size below (MiB)", "min": 0, "max": 102400, "step": 100, "defaultValue": 500 },
      { "key": "showSize", "type": "enum", "label": "Show size in bar", "options": ["true", "false"], "defaultValue": "true" }
    ]
  }
}
```

It MUST pass `omarchy-plugin-validate`. Whether `"activation": "on-demand"`
fits a widget with a background timer gets checked against Omarchy's develop
docs before v0.3.

### 10.2 Files

```
plugin/Panel.qml      Panel root: BarIconButton + KeyboardPanel, IpcHandler
plugin/Scanner.qml    Process + Timer + FileView on scan.json
plugin/CategoryRow.qml
plugin/assets/        icon
```

These follow the structure of first-party `omarchy.agents`: one `bar-widget`
whose QML owns its panel, using `qs.Commons` / `qs.Ui` components.

### 10.3 Behaviour

- **Bar button:**
  - Shows the icon, plus the reclaimable size if `showSize` is on and the size
    is ≥ `hideBelowMiB`.
  - `active` (highlighted) when reclaimable is > 10 GiB or the root disk is
    > 90% used.
  - Left click toggles the panel. Right click runs `molarchy analyze` in a
    floating terminal (`omarchy-launch-floating-terminal-with-presentation`).
- **Scanner:**
  - On load, reads `scan.json` with a `FileView` that watches for changes.
  - A `Timer` runs `molarchy scan --quiet` every `scanIntervalHours`, and
    immediately if `scan.json` is missing or older than the interval.
  - Exit 11 (busy) is ignored silently.
- **Panel:**
  - Hero: total reclaimable, "scanned 3 h ago", and a Rescan button.
  - Rows for `ok` categories: label, size, note, and a Clean button.
    - Non-root rows run `molarchy clean --only <id> --yes --json`.
    - Root rows run `pkexec /usr/lib/molarchy/lib/molarchy-root …`, with arguments
      built from the scan.
    - Review-type categories (`orphans`, `docker-containers`, `leftovers`) show "Review…", which
      opens `molarchy clean --only <id>` in a floating terminal.
  - Footer: **Clean all** (ticked-by-default categories only, root ones batched
    into a single pkexec prompt), **Analyze**, **Purge…** (opens
    `molarchy purge` in a terminal) and **Status**.
  - While a clean runs, the row shows a spinner. On completion it shows
    `freed X` and triggers a rescan.
- **States:**
  - CLI missing: the icon is dimmed and the panel says
    "Install the CLI: `yay -S molarchy`".
  - `scan.json` schema newer than supported: the panel says "Update the
    plugin".
  - Scan error: the last good data is kept and an error line is shown.
- **IPC** target `guzhane.molarchy`: `open`, `close`, `toggle`, `rescan`.

## 11. Packaging

`packaging/aur/PKGBUILD`:

- `pkgname=molarchy`, `arch=(x86_64 aarch64)`, `license=(MIT)`
- `depends=(bash coreutils findutils gawk jq gum glib2 pacman)`
- `optdepends=('pacman-contrib: pacman cache cleaning' 'polkit: panel root actions' 'snapper: snapshot pruning' 'docker: docker cleanup' 'flatpak: flatpak cleanup' 'smartmontools: disk health')`
- `makedepends=(go)`. The Go binaries are built with `-trimpath`, `CGO_ENABLED=0`,
  version stamped by `-ldflags`.
- A `molarchy-bin` variant MAY follow, using release tarballs.

## 12. Testing

### 12.1 Layout

```
tests/
  helpers.bash          fake HOME, PATH stubs, assertions
  fixtures/             tree builders (functions, not tarballs)
  stubs/                fake pacman, paccache, journalctl, docker, snapper, flatpak, sudo, pkexec, gio
  unit/*.bats           lib: size parsing, config parser, whitelist matching, safety checks
  categories/*.bats     one per category
  commands/*.bats       clean, scan, purge, installer, uninstall, optimize, history
  e2e/*.bats            container-only: real pacman, journalctl, paccache
cmd/*/..._test.go
```

### 12.2 Harness rules

- Every test runs with `HOME=$BATS_TEST_TMPDIR/home` and the `XDG_*`
  variables pointed inside it.
- `PATH` puts `tests/stubs` first. Stubs record their invocations to
  `$BATS_TEST_TMPDIR/calls.log` and replay canned output from fixtures.
- A guard in `helpers.bash` aborts the suite if `HOME` resolves to the real
  home.

### 12.3 Required cases

Every category MUST have tests for:

1. `detect` → unavailable when the tool or path is absent.
2. `scan` reports the exact fixture byte count and the expected `note`.
3. `clean` removes exactly the reported items, and nothing else survives or
   dies unexpectedly (a tree snapshot is compared before and after).
4. Whitelisted paths survive.
5. `--dry-run` changes nothing (tree snapshot unchanged, no log lines).

Safety tests MUST cover:

- every refusal rule in §6.1, including symlinks to outside paths, `..`
  traversal, newline in names, `$HOME` itself and package-owned files;
- an unreadable whitelist giving exit 10;
- a direct `rm` anywhere in `cli/` other than `lib/safety.sh` failing the
  lint test.

Purge MUST cover: git-tracked artifact kept, nested repo kept, idle versus
active preselection, `target` without `Cargo.toml` ignored.

The plugin is covered by `omarchy-plugin-validate` in CI on an Omarchy-like
container. The QML is tested manually per release using the checklist in
`docs/release.md`.

### 12.4 CI (GitHub Actions)

| Job | Image | Runs |
|---|---|---|
| lint | ubuntu | shellcheck, shfmt, `go vet`, jq-validate `manifest.json` |
| unit | `archlinux:latest` | bats unit, categories and commands |
| e2e | `archlinux:latest` | bats e2e as root-capable user with real pacman, paccache and journalctl |
| go | ubuntu | `go test ./...` |
| pkg | `archlinux:latest` | `makepkg` the PKGBUILD, `namcap` |

## 13. Non-functional

- **Speed:** a full `scan` on a typical desktop (≤ 1 M files in `$HOME`) SHOULD
  finish in under 10 s. Categories run in parallel, and `du` is called once
  per root path, never per file.
- **Resources:** scans run under `nice -n 10 ionice -c3` (each where
  available).
- **Idempotence:** a second `clean --yes` right after the first reports ~0 and
  succeeds.
- **Signals:** SIGINT during clean finishes the current item, logs, and exits
  130. Partially cleaned categories report what was freed (`result: "failed"`,
  `reason: "interrupted"`); categories not yet started are left out. `purge`,
  `installer` and `uninstall` likewise finish and log the item in hand.
  SIGINT during a scan stops the category scans too.
- **Privacy:** nothing is sent anywhere. `scan.json` and the oplog are
  `0600`.

## 14. Decisions taken in this spec

| Topic | Decision | Why |
|---|---|---|
| Snapshot default | Keep 2 `number` snapshots, unticked by default | Omarchy's snapper already caps at 5 (`NUMBER_LIMIT=5`), so keeping 5 would never free anything |
| Snapshot sizing | Always "size unknown" in the scan; the root helper reports how many it deleted | snapper won't list snapshots for a normal user, and btrfs frees their space asynchronously anyway |
| Plugin kind | Single `bar-widget` that owns its panel and timer | Matches `omarchy.agents`. No separate `service` kind needed |
| Background scan | Plugin timer, not a systemd unit | Plain-Arch users can add a user timer running `molarchy scan` (documented, not installed) |
| Root execution | Fixed-action root helper via sudo/pkexec | No arbitrary paths ever run as root |
| Default ticks | All ticked except `snapshots`, `docker-containers` and `leftovers` | These are the only categories that can remove something a user might want |
| Docker sizing | Dangling images only, not `docker system df`'s image figure | That figure counts every tagged image no container uses, which `image prune` never removes, so the total could never reach zero |
| Stopped containers | Own category, unticked, per-container review | A stopped container is often a compose stack that is merely down |
| `/var/tmp` deletion | `find -execdir unlink` in the root helper | The directory is world-writable; a full path could be redirected through a swapped symlink while root is deleting |
| maven / huggingface | Report only | Costly or impossible to rebuild |

## 15. Open questions

1. Does the plugin need `"activation": "on-demand"`, and does it allow a
   long-lived timer? Check against plugins.omarchy.org/develop before v0.3.
2. pkexec for "Clean all": one helper call per action means one prompt each
   unless `auth_admin_keep` covers the batch. Verify, otherwise add a
   `molarchy-root batch` action.
3. Should `dev-caches` grow a `--deep` level (go modcache, the whole pnpm
   store) exposed as a separate category?
