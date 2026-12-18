<p>
  <img src="assets/logo.svg" width="64" alt="Molarchy pixel mole">
</p>

# molarchy

Clean your Arch system in one quiet pass.

A [Mole](https://github.com/tw93/Mole)-inspired cleaner and maintenance CLI for Arch Linux and [Omarchy](https://omarchy.org). Scans 16 cache, log, snapshot, and leftover categories. Shows what it found. Deletes only what you pick.

[Website](https://guzhane.github.io/molarchy/) · [Spec](SPEC.md) · [Design](DESIGN.md) · [License](LICENSE)

> Early development. The CLI works today (`clean`, `check`, `scan`, `purge`, `installer`, `uninstall`, `optimize`, `analyze`, `status`, `history`). The Omarchy bar plugin is still planned.

```text
$ molarchy clean --dry-run
Dev tool caches     4.1 GiB   npm, pnpm, uv, bun
Btrfs snapshots     3.6 GiB   keeps last 2
Docker leftovers    2.3 GiB   volumes kept
Browser binaries    1.8 GiB   playwright
Pacman cache        1.2 GiB   keeps 1 version
Browser caches    920.0 MiB   skips open
Systemd journal   640.0 MiB   keeps 200M
App leftovers     410.0 MiB   to Trash
──────────────────────────────
Reclaimable        15.2 GiB   dry run
```

## Install

Requires `bash` ≥ 5.1, `jq`, `gum`, and `glib2` (all included on Omarchy).

```bash
curl -fsSL https://raw.githubusercontent.com/guzhane/molarchy/main/install.sh | bash
```

Downloads the latest prebuilt release (verified with `SHA256SUMS`) into `~/.local` — no Go toolchain needed.

### From source

Requires `go` in addition to the runtime dependencies above.

```bash
git clone https://github.com/guzhane/molarchy && cd molarchy
make install PREFIX=~/.local
molarchy clean --dry-run
```

### Omarchy plugin *(planned)*

```bash
omarchy plugin add https://github.com/guzhane/molarchy --enable
```

## Commands

Run `molarchy` with no arguments for an interactive menu.

| Command | Description |
|---|---|
| `molarchy clean` | Scan 16 categories and pick what to remove (`--dry-run`, `--yes`, `--json`) |
| `molarchy check` | Dry-run all cleanups in one report, then choose what to run |
| `molarchy purge [path]` | Clear build folders (`node_modules`, `target`, `.venv`, `dist`) in idle projects |
| `molarchy analyze [path]` | Interactive disk explorer TUI with vim keys |
| `molarchy status` | Live CPU, memory, disk, network, battery, and process dashboard |
| `molarchy uninstall <app>` | Remove a package along with its leftover config, data, and cache |
| `molarchy optimize` | Maintenance: `fstrim`, btrfs health, DNS/font/desktop caches, failed units, SMART |
| `molarchy installer` | Find leftover ISOs, AppImages, and package files in Downloads |
| `molarchy history` | Show everything Molarchy has deleted and when |

## What it cleans

Categories auto-detect what is installed. No Docker means no Docker row; no snapper means no snapshot row.

- **System** *(asks for `sudo`)* — Pacman cache, orphaned packages, systemd journal above cap, core dumps, `/var/tmp`, old Btrfs snapshots.
- **Developer** — npm, pnpm, yarn, bun, uv, pip, go, cargo, gradle, node-gyp, Playwright/Puppeteer browsers, dangling Docker images and build cache, stopped containers (opt-in), AUR helper build dirs (`yay`, `paru`).
- **Desktop** — Browser caches (skipped while open), thumbnails and shader caches, unused Flatpak runtimes, Trash, uninstalled app leftovers in `~/.config`, `~/.local/share`, and `~/.cache`.

## Guardrails

- `--dry-run` works on every destructive command.
- Run as your normal user; `sudo` (or polkit in the Omarchy panel) is requested only for system categories.
- Rebuildable caches delete outright; app data and user files move to Trash.
- Refuses `/`, `$HOME`, system directories, package-owned files, and symlinks escaping a target.
- `purge` skips projects touched in the last 7 days, git-tracked files, and nested repos.
- Whitelist paths in `~/.config/molarchy/whitelist`. If the file cannot be read, Molarchy stops rather than guessing.
- Never touches Docker volumes, running containers, your current Btrfs snapshot, or unselected items.
- Every deletion is logged to `molarchy history`.

## Development

```bash
mise install      # pinned go, bats, shellcheck, shfmt
mise run build    # build Go helpers (analyze, status) into cli/bin
mise run test     # Go tests + bats against a throwaway $HOME
mise run lint
```

## Roadmap

- [x] **v0.1** — `clean`, `scan`, `history`, 7 user categories, whitelist, audit log
- [x] **v0.2** — System categories via root helper, app leftovers, Flatpak, `purge`, `installer`, Arch CI
- [x] **v0.3** — `analyze` disk explorer and `status` dashboard (Go)
- [x] **v0.4** — `uninstall`, `optimize`, shell completions, `update`, `remove`
- [ ] **v0.5** — Omarchy plugin (bar widget, panel, background scan)
- [ ] **v1.0** — AUR package and Omarchy plugins listing

## Credits

Inspired by [Mole](https://github.com/tw93/Mole) by [@tw93](https://github.com/tw93). Built for [Omarchy](https://omarchy.org) and Arch Linux; not affiliated with either project.

[MIT](LICENSE)
