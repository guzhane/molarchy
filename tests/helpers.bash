# Shared bats setup (SPEC §12.2): every test gets a throwaway $HOME, and PATH
# starts with stubs so no real docker, mise or npm is ever touched.

REPO_DIR=$(cd "$BATS_TEST_DIRNAME/.." && while [[ ! -d cli && $PWD != / ]]; do cd ..; done && pwd)
STUBS_DIR=$REPO_DIR/tests/stubs

setup_env() {
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
  export XDG_CONFIG_HOME=$HOME/.config XDG_CACHE_HOME=$HOME/.cache
  export XDG_DATA_HOME=$HOME/.local/share XDG_STATE_HOME=$HOME/.local/state
  export PATH=$STUBS_DIR:/usr/bin:/bin
  export STUB_LOG=$BATS_TEST_TMPDIR/calls.log
  export MOLARCHY_NO_RESCAN=1 NO_COLOR=1
  unset STUB_RUNNING STUB_DOCKER MOLARCHY_EXCLUDE_CATEGORIES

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
