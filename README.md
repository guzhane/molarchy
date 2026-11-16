<div align="center">

<img src="assets/logo.svg" width="120" alt="Molarchy logo: a mole peeking out of a molehill">

# Molarchy

**Dig up the gigabytes your Arch system has been hiding.**

A [Mole](https://github.com/tw93/Mole)-style cleaner and maintenance tool for Arch Linux,<br>
with a native bar widget and panel for [Omarchy](https://omarchy.org).

![Status: early development](https://img.shields.io/badge/status-early%20development-e0af68?style=flat-square)
![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793d1?style=flat-square&logo=archlinux&logoColor=white)
![Omarchy plugin](https://img.shields.io/badge/Omarchy-plugin-7aa2f7?style=flat-square)
![Bash + Go](https://img.shields.io/badge/built%20with-bash%20%2B%20go-9ece6a?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-bb9af7?style=flat-square)](#license)

[Features](#features) · [What gets cleaned](#what-gets-cleaned) · [Safety](#safety) · [Omarchy plugin](#omarchy-plugin) · [Roadmap](#roadmap)

</div>

> [!WARNING]
> **Early development.** The whole CLI works: `clean` (16 categories, system
> ones included), `scan`, `purge`, `installer`, `uninstall`, `optimize`,
> `analyze`, `status` and `history`. The Omarchy plugin and the AUR package
> are still planned. The full spec is in
> [SPEC.md](SPEC.md), and the screenshot below is a mock-up.

<p align="center">
  <img src="assets/clean-preview.svg" width="720" alt="Mock-up of molarchy clean: a table of categories with reclaimable sizes totalling 15.2 GiB, followed by a checklist to pick what to clean">
</p>

## Why

Mole is a great all-in-one cleaner for macOS. Linux has the pieces (`paccache`,
`journalctl`, `dua`, `btop`, `docker system prune`, ...) but no single tool that
ties them together: one scan, one summary, one clean.

Molarchy brings that experience to Arch:

- 🔍 **One scan, one summary.** It finds reclaimable space across the system, user caches, dev tools, containers and snapshots.
- ☑️ **You pick, it cleans.** Nothing is deleted until you've seen the list, or you've opted in with `--yes`.
- 🧩 **Works everywhere, shines on Omarchy.** The CLI runs on any Arch install. On Omarchy it adds a bar widget and a one-click panel.

## Features

| Command | What it does |
|---|---|
| `molarchy check` | Dry-runs everything below and shows one report, then lets you pick what to run for real |
| `molarchy clean` | Scans 16 categories of caches, logs, temp files and leftovers, shows what each would free, then cleans what you pick |
| `molarchy uninstall <app>` | Removes a package **and** the config, data and cache it leaves behind. Your personal data is kept unless you ask |
| `molarchy optimize` | Maintenance: `fstrim`, memory caches, btrfs health, DNS flush, font and desktop cache rebuilds, failed units, SMART, Docker report |
| `molarchy analyze [path]` | Interactive disk explorer TUI with vim keys, filtering and moves to Trash |
| `molarchy status` | Live dashboard for CPU, memory, disk, network, battery and processes, with a health score |
| `molarchy purge` | Finds `node_modules`, `target`, `.venv`, `dist` and similar in projects you haven't touched lately |
| `molarchy installer` | Finds leftover ISOs, AppImages and package files in Downloads |
| `molarchy history` | Shows everything Molarchy has deleted, and when |

Running `molarchy` with no arguments opens an interactive menu.

## What gets cleaned

<table>
<tr>
<td valign="top" width="33%">

**🖥️ System** <sub>(asks for root)</sub>

- Pacman cache: old versions and uninstalled packages
- Orphaned packages
- Systemd journal, above a size cap
- Core dumps
- `/var/tmp`
- Btrfs snapshots, beyond the last N

</td>
<td valign="top" width="33%">

**👩‍💻 Developer**

- npm, pnpm, yarn, bun
- uv, pip
- go, cargo
- gradle, node-gyp
- Playwright and Puppeteer browsers
- Docker: dangling images and build cache
- Stopped Docker containers, only the ones you pick
- AUR helper build dirs (yay, paru)

</td>
<td valign="top" width="33%">

**🗂️ Desktop**

- Browser caches, skipped while the browser is open
- Thumbnails and shader caches
- Flatpak unused runtimes
- Trash
- Leftovers from uninstalled apps in `~/.config`, `~/.local/share` and `~/.cache`

</td>
</tr>
</table>

Every category detects what's actually installed. No Docker means no Docker
row, and no snapper means no snapshot row.

## Safety

Molarchy deletes things on other people's machines, so it's conservative by
default:

- ✅ **Preview first:** `--dry-run` works on every destructive command.
- ✅ **Root only when needed:** run it as yourself. It asks for `sudo` (or polkit in the panel) only for system categories.
- ✅ **Rebuildable vs. irreplaceable:** caches and build artifacts are deleted outright. App data and user files go to the **Trash**.
- ✅ **Protected paths:** it refuses `/`, `$HOME`, system dirs and package-owned files, and won't follow symlinks out of a target.
- ✅ **Purge respects your work:** projects active in the last 7 days, git-tracked files and nested repos are left alone, and in a git repo a `build` or `dist` folder counts only if git ignores it.
- ✅ **Whitelist:** list paths in `~/.config/molarchy/whitelist`. If the whitelist can't be read, Molarchy stops rather than guessing.
- ✅ **Audit log:** every deletion is recorded. See `molarchy history`.
- ✅ **Never touched:** Docker volumes, running containers, your current snapshot, and anything you didn't select.

## Omarchy plugin

On Omarchy, Molarchy adds itself to the bar:

```
  ┌──────────────────────────────────────────────┐
  │  ◖ 15.2G                                     │  ← bar widget
  └──────────────────────────────────────────────┘
  ┌─ Molarchy ───────────────────────────────────┐
  │  Dev tool caches        4.1 GiB    [ Clean ] │
  │  Snapshots              3.6 GiB    [ Clean ] │  ← panel
  │  Docker leftovers       2.3 GiB    [ Clean ] │
  │  …                                           │
  │  [ Clean all ]   [ Analyze ]   [ Purge… ]    │
  └──────────────────────────────────────────────┘
```

- The **bar widget** shows how much you could reclaim at a glance.
- The **panel** has one-click cleaning per category. System categories ask for your password through Omarchy's polkit prompt.
- A **background scan** runs daily (configurable) and after each clean, so the widget never slows your bar down.

## How it fits together

```mermaid
flowchart LR
    subgraph CLI["molarchy CLI (bash)"]
        C["categories/*<br/>detect · size · clean"]
        P["purge · installer<br/>uninstall · optimize"]
    end
    subgraph GO["Go binaries"]
        A[analyze]
        S[status]
    end
    C -->|--json| J[(scan.json)]
    J --> W[Bar widget]
    J --> PN[Panel]
    PN -->|clean / pkexec| C
    PN --> A
    U((you)) --> CLI
    U --> GO
```

Each cleaning category is a small self-contained bash module with `detect`,
`size` and `clean` functions, so adding support for a new tool is one file and
one test.

## Install

### From source (works today)

```bash
git clone https://github.com/guzhane/molarchy && cd molarchy
./cli/molarchy clean --dry-run     # see what you'd reclaim
ln -s "$PWD/cli/molarchy" ~/.local/bin/molarchy
```

Needs `bash` ≥ 5.1, `jq`, `gum` and `glib2`, all already on Omarchy.

### Packages (planned)

```bash
# 1. The CLI (AUR)
yay -S molarchy

# 2. The Omarchy plugin (optional)
omarchy plugin add https://github.com/guzhane/molarchy --enable
```

## Usage

```bash
molarchy clean --dry-run      # see what you'd reclaim, delete nothing
molarchy clean                # pick from a checklist
molarchy clean --yes          # clean everything, no questions (great for timers)
molarchy purge ~/Projects     # clear build artifacts from idle projects
molarchy analyze ~            # explore what's taking up space
molarchy status --json | jq   # machine-readable health
```

## Development

```bash
mise install      # go, bats, shellcheck, shfmt at pinned versions
mise run build    # the Go helpers (analyze, status) into cli/bin
mise run test     # Go tests, then bats against a throwaway $HOME with stubbed tools
mise run lint
```

## Roadmap

- [x] Design ([DESIGN.md](DESIGN.md))
- [x] **v0.1:** `clean`, `scan`, `history` with 7 user-level categories, `--dry-run`/`--yes`/`--json`, whitelist, audit log, 70 tests
- [x] **v0.2:** system categories through a root helper (pacman, orphans, journal, core dumps, temp files, snapshots), app leftovers, flatpak, `purge`, `installer`, Arch CI
- [x] **v0.3:** `analyze` disk explorer and `status` dashboard (Go)
- [x] **v0.4:** `uninstall`, `optimize`, shell completions, `update`, `remove`
- [ ] **v0.5:** Omarchy plugin: bar widget, panel, background scan
- [ ] **v1.0:** AUR package, plugins site listing

## Molarchy vs. Mole

<details>
<summary>How each Mole command maps over</summary>

| Mole | Molarchy | |
|---|---|---|
| `mo clean` | `molarchy clean` | ✅ plus snapshots, flatpak and pacman |
| | `molarchy check` | ➕ dry-runs every command below and shows one report, then lets you pick what to run for real |
| `mo uninstall` | `molarchy uninstall` | ✅ pacman, AUR, flatpak, Omarchy web apps |
| `mo optimize` | `molarchy optimize` | ✅ Linux maintenance tasks |
| `mo analyze` | `molarchy analyze` | ✅ |
| `mo status` | `molarchy status` | ✅ |
| `mo purge` | `molarchy purge` | ✅ |
| `mo installer` | `molarchy installer` | ✅ ISOs, AppImages, packages |
| `mo history` | `molarchy history` | ✅ |
| `mo slim` | | ❌ macOS-specific (universal binaries) |
| `mo touchid` | | ❌ Omarchy already sets up fingerprint and FIDO2 for sudo |

</details>

## Credits

Molarchy is inspired by [Mole](https://github.com/tw93/Mole) by
[@tw93](https://github.com/tw93), and built for [Omarchy](https://omarchy.org)
and the wider Arch community. It isn't affiliated with either project.

## License

[MIT](LICENSE)
