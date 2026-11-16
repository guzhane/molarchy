# Molarchy design

Molarchy is a system cleaner and maintenance tool for Arch Linux, with an
Omarchy shell plugin. It aims for feature parity with
[Mole](https://github.com/tw93/Mole), which is macOS-only, and adapts each
feature to Linux.

It is for everyone running Arch, not one machine. Every cleaner detects what is
installed and does nothing when its tool or path is absent.

## Goals

- One command scans the whole system and shows a single summary of what can be
  reclaimed. One pass cleans what the user picks.
- Cover everything Mole covers, plus Linux-specific wins such as btrfs
  snapshots and flatpak runtimes.
- Never delete anything the user has not seen in a preview or explicitly
  opted into with `--yes`.
- Feel native on Omarchy (gum prompts, a bar widget, a panel, polkit) while the
  CLI keeps working on plain Arch.

## Non-goals

- Mole's `slim` (it strips Intel code from universal macOS apps) has no Linux
  equivalent.
- Mole's `touchid`: Omarchy already sets up fingerprint and FIDO2 for sudo.
- Distros other than Arch, and package managers other than pacman, AUR helpers
  and flatpak.

## Platform

| Layer | Requires | Notes |
|---|---|---|
| CLI (`molarchy`) | Arch Linux, bash, gum, coreutils | Features switch on based on what exists: snapper, docker, flatpak, Omarchy web apps |
| Go binaries (`analyze`, `status`) | Shipped prebuilt via AUR | Nothing needed at runtime |
| Plugin | Omarchy shell | Calls the CLI. Shows a hint if the CLI is missing |

## Commands

All destructive commands support `--dry-run`, `--yes`, `--debug` and `--json`.

### `molarchy clean`

Scans every category, prints a size table, then opens a gum checklist with
everything ticked. `--dry-run` stops after the table. `--yes` skips the
checklist. A non-interactive run without `--yes` only reports.

| Category | What | How | Root |
|---|---|---|---|
| Pacman cache | Old package versions, uninstalled packages | `paccache -rk1`, `paccache -ruk0` (goes further than omarchy-update's `-rk2`) | yes |
| AUR helper cache | yay/paru build dirs | Clear `~/.cache/yay`, `~/.cache/paru` | no |
| Orphaned packages | `pacman -Qtdq` | `pacman -Rns`, with the list shown first | yes |
| Flatpak | Unused runtimes | `flatpak uninstall --unused` | no |
| Journal | Logs over a size cap | `journalctl --vacuum-size` (default 200M) | yes |
| Core dumps | `/var/lib/systemd/coredump` | Delete | yes |
| Temp files | Old files in `/var/tmp`, `~/.local/share/Trash` | Age-based for `/var/tmp`; Trash is emptied | partly |
| Snapshots | Btrfs snapper snapshots | Keep the newest N `number` snapshots (default 2; Omarchy's snapper already caps at 5). Unticked by default | yes |
| Dev tool caches | npm, pnpm, yarn, bun, uv, pip, go, cargo, node-gyp, gradle, ... | The tool's own clean command if one exists, otherwise delete the cache dir. maven and huggingface are sized but kept | no |
| Browser binaries | Playwright, Puppeteer | Delete; they download again on demand | no |
| Browser caches | Chromium, Chrome, Brave, Helium, Firefox, ... | Delete, skipped while that browser is running | no |
| App caches | Thumbnails, shader caches, other `~/.cache` entries for known apps | Delete | no |
| Docker | Dangling images, build cache | `docker image prune`, `docker builder prune`. Volumes are never touched | no |
| Stopped containers | Containers that are not running and hold space, picked one by one | `docker container rm`. Unticked by default: often a compose stack that is merely down | no |
| App leftovers | `~/.config/X`, `~/.local/share/X`, `~/.cache/X` for apps no longer installed | Match against installed packages and desktop entries. Goes to Trash | no |

Each category is a self-contained module with `detect`, `size` and `clean`
functions (see Architecture).

### `molarchy uninstall <app>`

Removes the package (`pacman -Rns`, AUR, flatpak, Omarchy web apps and TUIs),
then finds and offers the app's leftovers: config, data, cache, `.desktop`
entries and autostart files. Personal data is kept unless you pass
`--with-data`, or press `D` in the preview to select it. Leftovers go to Trash
unless you pass `--permanent`. References in shell rc files or hooks are listed
by file and line, never edited. `--list --json` lists the apps that can be
uninstalled.

### `molarchy optimize`

Bounded maintenance. Each task is skipped, with a reason, when it is
unavailable or unnecessary.

- `fstrim` on mounted SSDs
- Btrfs: scrub status, and a balance check when metadata is near full
- Flush the DNS cache (systemd-resolved)
- Rebuild the font cache, desktop database and icon caches
- Report failed systemd units
- SMART health (when smartctl is present)

### `molarchy analyze [path]`

A Go TUI disk explorer: arrow and vim navigation, filtering, multi-select, and
confirmed moves to Trash. Other mounts are skipped unless you pass them as the
path. `--json <path>` outputs a tree with `scan_status`
(`complete`/`partial`/`unavailable`).

### `molarchy status`

A Go TUI dashboard showing CPU, memory, disk I/O, network, battery and the top
processes, with a health score. Output is JSON when piped or with `--json`, and
`--watch --interval 2s` streams newline-delimited JSON. It never changes
anything.

### `molarchy purge`

Finds rebuildable project artifacts: `node_modules`, `target` (with a
Cargo.toml next to it), `.venv`/`venv` (with pyproject.toml or
requirements.txt), `build`, `dist`, `.next`, `.nuxt`, `.svelte-kit`, `.turbo`,
`.parcel-cache`, `.gradle`, `.dart_tool` and similar. Results are grouped by
project and deleted permanently, and only the items you confirm.

- Projects with activity in the last 7 days are left unselected.
- Skips directories with deploy keys, nested git repos and git-tracked files.
- Default scan paths are `~/Projects`, `~/GitHub`, `~/dev`, `~/Work`, `~/code`
  and `~/src`. Change them with `molarchy purge --paths`, which saves to
  `~/.config/molarchy/purge_paths`.
- CLI only. The plugin panel shows the total and a button that opens it in a
  terminal.

### `molarchy installer`

Finds leftover installers in `~/Downloads`, `~/Desktop` and the AUR helper
caches: `.iso`, `.img`, `.AppImage`, `.pkg.tar.zst`, `.deb`, `.rpm`, and
archives of installers. Shows the size and where each came from before
removing.

### Housekeeping

- `molarchy history [--json]`: reads the operations log.
- `molarchy completion <fish|bash|zsh>`
- `molarchy update`: updates through the AUR helper when installed that way.
- `molarchy remove`: uninstalls molarchy and its state.
- `molarchy` with no arguments opens an interactive gum menu.

## Safety

- Run as a normal user. Root is requested only for categories that need it:
  `sudo` in the CLI, `pkexec` from the panel through Omarchy's polkit agent.
- Paths are validated before deletion. Molarchy refuses `/`, `$HOME` and system
  directories, anything a pacman package owns, and symlinks pointing outside
  the target. If it cannot prove an item is safe, it skips it.
- Deletion style follows Mole: caches and build artifacts are deleted
  permanently, while user files and app data (uninstall, analyze, app
  leftovers) go to the XDG Trash via `gio trash`.
- Whitelist at `~/.config/molarchy/whitelist`, managed with `--whitelist`. If
  the whitelist exists but cannot be read, `clean`, `purge` and `optimize`
  stop.
- Every deletion is logged to `~/.local/state/molarchy/operations.log`.
  Logging can be turned off with `MOLARCHY_NO_OPLOG=1`.

## Omarchy plugin

- **Bar widget:** an icon and the reclaimable size, read from the cached scan.
- **Panel:** one row per category showing size and note, with a Clean button
  per row and Clean all. Also shows snapshot usage, the purge total with an
  "Open in terminal" button, and buttons for analyze and status.
- **Scanner:** a timer inside the widget runs `molarchy scan` on a
  configurable interval (default daily) and after each clean. The scan writes
  `~/.cache/molarchy/scan.json`, which the widget reads. It's a single
  `bar-widget` plugin that owns its panel, like Omarchy's own `agents` plugin.
- Root categories run through `pkexec` and a fixed-action root helper
  (`molarchy-root`) that never takes arbitrary paths.
- If the `molarchy` CLI is not on PATH, the widget shows an install hint.

## Architecture

One repository. `omarchy plugin add` expects `manifest.json` at the repo root,
so the plugin lives there and the CLI sits beside it.

```
manifest.json          Omarchy plugin manifest
plugin/                QML: bar widget + panel + scan timer
cli/
  molarchy             entry point and dispatch
  lib/                 shared helpers: ui, sizes, safety, oplog, json
  categories/          one file per clean category: detect / size / clean
  commands/            uninstall, optimize, purge, installer, ...
cmd/
  analyze/             Go (Bubble Tea)
  status/              Go (Bubble Tea)
tests/
  bats/                fake-$HOME fixtures
packaging/aur/         PKGBUILD
completions/
LICENSE                MIT
```

### Category contract

Every file in `cli/categories/` defines:

```bash
id=pacman
label="Pacman package cache"
needs_root=1

detect() { ... }   # exit 0 if this category applies on this machine
size()   { ... }   # print reclaimable bytes; may set NOTE
clean()  { ... }   # perform the cleanup; honours DRY_RUN
```

`molarchy clean --json` serializes each category as
`{id, label, bytes, note, needsRoot}`. The plugin and the tests consume that
same output.

## Distribution

- **AUR** (`molarchy`): the CLI, prebuilt Go binaries and completions.
- **Plugin:** `omarchy plugin add https://github.com/<owner>/molarchy`, listed
  on plugins.omarchy.org (needs manifest, README, LICENSE).
- The plugin README tells users to install the AUR package first.

## Testing

- **bats with a fake `$HOME`:** each category runs against fixture caches, and
  the tests assert exactly what was deleted and what survived, including that
  whitelisted and protected paths are untouched.
- **CI in an `archlinux` container** (GitHub Actions): real pacman, paccache
  and journalctl, so the root categories run against real tools.
- `go test` for analyze and status.

## Milestones

1. **v0.1 clean:** the CLI skeleton, the category contract, all user-level
   categories, `--dry-run`/`--yes`/`--json`, the whitelist, the oplog, bats
   tests.
2. **v0.2 root and purge:** the pacman, orphans, journal, core dump and
   snapshot categories, `purge`, `installer`, CI in an Arch container.
3. **v0.3 plugin:** manifest, service, bar widget, panel, pkexec flow.
4. **v0.4 analyze and status:** the Go TUIs and their JSON modes.
5. **v0.5 uninstall and optimize:** leftover-aware uninstall, maintenance
   tasks.
6. **v1.0:** AUR package, completions, update/remove, plugins site listing.

## Open questions

Resolved in [SPEC.md](SPEC.md) §14: the snapshot default, leftover matching
and the plugin id (`guzhane.molarchy`). Remaining questions are in SPEC.md §15.
