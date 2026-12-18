# Contributing to Molarchy

Contributions are welcome — bug fixes, new cleaning categories, and
improvements to the CLI or Go helpers.

## Setup

Install the pinned toolchain with [mise](https://mise.jdx.dev):

```bash
mise install      # go, bats, shellcheck, shfmt
mise run build    # build analyze and status into cli/bin/
mise run test     # Go tests + Bats suite (runs against a throwaway $HOME)
mise run lint     # shellcheck, shfmt, go vet, gofmt
```

Arch runtime dependencies for running the Bats suite locally: `bash` ≥ 5.1,
`jq`, `gum`, `glib2`, `git`, `util-linux`, `procps-ng`, and `pacman-contrib`.

## Safety rules

Molarchy deletes things on other people's machines, so every change must keep
the safety guarantees intact (see [SPEC.md](SPEC.md) §6):

- **Never call `rm` directly** outside `cli/lib/safety.sh`. Use `safe_remove`,
  `safe_remove_contents`, `safe_trash`, or `run_tool`. A test in
  `tests/unit/lint.bats` enforces this.
- **Respect `--dry-run`** on every destructive path: zero filesystem changes,
  zero audit log entries.
- **Keep root minimal:** only `cli/lib/molarchy-root` runs as root, and it must
  never accept arbitrary paths or read user config/whitelist files.
- **Never touch irreplaceable data by default:** caches and rebuildable artifacts
  can be removed; user/app data goes to Trash.

## Adding a cleaning category

Each category is a self-contained file in `cli/categories/<id>.sh` declaring:

- `CATEGORY_ID=<id>` (matching the filename)
- `CATEGORY_LABEL="..."`
- `CATEGORY_GROUP=system|developer|desktop`
- `category_detect`, `category_scan`, and `category_clean` functions

Add matching Bats tests under `tests/categories/` using the stubbed environment
in `tests/helpers.bash`, and update shell completions if needed (tested in
`tests/commands/housekeeping.bats`).

## Submitting a pull request

1. Run `mise run lint` and `mise run test` and make sure everything passes.
2. Keep PRs focused and include tests for new behaviour or bug fixes.
3. Update `SPEC.md` or `README.md` if you change user-facing flags, output, or
   categories.
