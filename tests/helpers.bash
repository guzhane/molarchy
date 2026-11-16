# Shared bats setup (SPEC §12.2): every test gets a throwaway $HOME, and PATH
# starts with stubs so no real docker, mise or npm is ever touched.

REPO_DIR=$(cd "$BATS_TEST_DIRNAME/.." && while [[ ! -d cli && $PWD != / ]]; do cd ..; done && pwd)
STUBS_DIR=$REPO_DIR/tests/stubs

setup_env() {
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
  # A real home has these; without them, molarchy creating its own state dir
  # would show up as a change in tree snapshots.
  mkdir -p "$HOME/.cache" "$HOME/.local/state"
  export XDG_CONFIG_HOME=$HOME/.config XDG_CACHE_HOME=$HOME/.cache
  export XDG_DATA_HOME=$HOME/.local/share XDG_STATE_HOME=$HOME/.local/state
  export PATH=$STUBS_DIR:/usr/bin:/bin
  export STUB_LOG=$BATS_TEST_TMPDIR/calls.log
  export MOLARCHY_NO_RESCAN=1 NO_COLOR=1
  unset STUB_RUNNING STUB_DOCKER STUB_ORPHANS STUB_PACKAGES STUB_PACCACHE STUB_JOURNAL \
    STUB_SNAPSHOTS STUB_SUDO_FAIL MOLARCHY_EXCLUDE_CATEGORIES STUB_PKG_FILES STUB_PACMAN_FAIL \
    STUB_FLATPAKS STUB_ACTIVE STUB_FAILED_UNITS STUB_FSTYPE STUB_SCRUB STUB_BTRFS_META STUB_SMART STUB_PACNEW \
    STUB_TOOL_FAIL STUB_REQUIRED_BY STUB_DOCKER_VOLUMES STUB_DOCKER_RM_FAIL STUB_DOCKER_BUILDX MOLARCHY_ROOT_VIA MOLARCHY_LOCK_WAIT

  # System locations live in the test dir too; absent until a test creates them.
  SYS=$BATS_TEST_TMPDIR/sys
  mkdir -p "$SYS"
  export MOLARCHY_COREDUMP_DIR=$SYS/coredump MOLARCHY_VARTMP_DIR=$SYS/vartmp
  export MOLARCHY_PACMAN_CACHE_DIR=$SYS/pkg MOLARCHY_SNAPPER_CONF=$SYS/snapper.conf
  export MOLARCHY_SNAPPER_CONFIG_DIR=$SYS/snapper-configs

  # Never let a test anywhere near a real home directory.
  if [[ $HOME != "$BATS_TEST_TMPDIR"/* || ! -d $HOME ]]; then
    echo "refusing to run: HOME=$HOME is not inside the test tmpdir" >&2
    exit 1
  fi
}

molarchy() { "$REPO_DIR/cli/molarchy" "$@"; }

# mkfile <path> <KiB>: real (incompressible, non-sparse) data.
mkfile() {
  mkdir -p "$(dirname "$1")"
  head -c $(($2 * 1024)) /dev/urandom >"$1"
}

# expected_bytes <path>...: what du reports, the same way molarchy measures.
expected_bytes() { du -s -c -B1 -x -- "$@" | awk 'END { print $1 }'; }

# tree: every path under $HOME except molarchy's own state, sorted.
tree() {
  find "$HOME" -mindepth 1 \
    -not -path "$XDG_CACHE_HOME/molarchy*" -not -path "$XDG_STATE_HOME/molarchy*" \
    -printf '%P\n' | sort
}

# category_json <envelope> <id>
category_json() { jq -c --arg id "$2" '.categories[] | select(.id == $id)' <<<"$1"; }

# Source the libraries into the test shell for unit tests.
load_libs() {
  LIB_DIR=$REPO_DIR/cli/lib
  CATEGORIES_DIR=$REPO_DIR/cli/categories
  # shellcheck source=../cli/lib/core.sh
  source "$LIB_DIR/core.sh"
  source "$LIB_DIR/config.sh"
  source "$LIB_DIR/whitelist.sh"
  source "$LIB_DIR/oplog.sh"
  source "$LIB_DIR/safety.sh"
}

# scan_only <id>: dry-run JSON envelope for one category.
scan_only() { molarchy clean --only "$1" --dry-run --json 2>/dev/null; }

# clean_only <id>: clean one category non-interactively, JSON envelope out.
clean_only() { molarchy clean --only "$1" --yes --json; }
