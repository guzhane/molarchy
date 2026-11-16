# shellcheck shell=bash
# Core helpers shared by every molarchy script: paths, output and sizes.

MOLARCHY_VERSION=0.4.0
MOLARCHY_SCHEMA=1

CONFIG_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/molarchy
CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/molarchy
STATE_DIR=${XDG_STATE_HOME:-$HOME/.local/state}/molarchy
CONFIG_FILE=$CONFIG_DIR/config
WHITELIST_FILE=$CONFIG_DIR/whitelist
SCAN_FILE=$CACHE_DIR/scan.json
LOCK_FILE=$CACHE_DIR/scan.lock
OPLOG_FILE=$STATE_DIR/operations.log

# Exit codes (SPEC §5.4).
EXIT_ERROR=1
EXIT_USAGE=2
EXIT_PARTIAL=3
EXIT_CANCELLED=4
EXIT_NO_ROOT=5
EXIT_WHITELIST=10
EXIT_LOCKED=11

export LC_ALL=C

# --- output -------------------------------------------------------------------

setup_colors() {
  local mode=${MOLARCHY_COLOR:-auto}
  if [[ $mode == always || ($mode == auto && -t 1 && -z ${NO_COLOR:-}) ]]; then
    C_RESET=$'\e[0m' C_BOLD=$'\e[1m' C_DIM=$'\e[2m'
    C_RED=$'\e[31m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_BLUE=$'\e[34m'
  else
    C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE=''
  fi
}
setup_colors

# Human output. Silent with --quiet, and with --json so stdout stays pure JSON.
say() { [[ ${MOLARCHY_QUIET:-0} == 1 || ${MOLARCHY_JSON:-0} == 1 ]] || printf '%s\n' "$*"; }
warn() { printf '%smolarchy: %s%s\n' "$C_YELLOW" "$*" "$C_RESET" >&2; }
debug() { [[ ${MOLARCHY_DEBUG:-0} != 1 ]] || printf 'debug[%s]: %s\n' "${CATEGORY_ID:-main}" "$*" >&2; }

# die <exit-code> <message>
die() {
  printf '%smolarchy: %s%s\n' "$C_RED" "$2" "$C_RESET" >&2
  exit "$1"
}

has() { command -v "$1" >/dev/null 2>&1; }

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

dry_run() { [[ ${DRY_RUN:-0} == 1 ]]; }

# --- interrupts (SPEC §13) -------------------------------------------------------

# Ctrl-C must not cut a deletion in half or leave it out of the log. Deleting
# code brackets each item with critical_begin / critical_end: an interrupt
# inside is remembered and acted on once the item is done and logged.
INTERRUPTED=0
CRITICAL=0

interrupted() { ((INTERRUPTED)); }

# interrupt_now: what to do once it is safe to stop. Category runners replace
# this with a no-op, because they still have their result to print.
interrupt_now() { exit 130; }

on_interrupt() {
  INTERRUPTED=1
  ((CRITICAL)) || interrupt_now
}

critical_begin() { CRITICAL=1; }
critical_end() {
  CRITICAL=0
  ! interrupted || interrupt_now
}

# uninterrupted <command...>: run it deaf to Ctrl-C, which the terminal sends
# to every process in the foreground, children included.
uninterrupted() (
  trap '' INT
  "$@"
)

# --- root -----------------------------------------------------------------------

# The CLI reaches root through sudo. The Omarchy panel has no terminal to
# prompt on, so it sets MOLARCHY_ROOT_VIA=pkexec and polkit asks instead.

# root_auth: get root up front so later calls don't prompt mid-run.
root_auth() {
  [[ ${MOLARCHY_ROOT_VIA:-sudo} == pkexec ]] && return 0
  sudo -v
}

# root_helper <action> [args...]: run one molarchy-root action as root (SPEC §6.4).
root_helper() {
  if [[ ${MOLARCHY_ROOT_VIA:-sudo} == pkexec ]]; then
    pkexec "$LIB_DIR/molarchy-root" "$@"
  else
    sudo -n "$LIB_DIR/molarchy-root" "$@"
  fi
}

# --- sizes --------------------------------------------------------------------

# human <bytes> -> "1.2 GiB"
human() {
  awk -v b="${1:-0}" 'BEGIN {
    split("B KiB MiB GiB TiB PiB", u, " ")
    i = 1
    while (b >= 1024 && i < 6) { b /= 1024; i++ }
    if (i == 1) printf "%d B\n", b; else printf "%.1f %s\n", b, u[i]
  }'
}

# parse_size <"200M" | "1.5GiB" | "512"> -> bytes (IEC). Fails on garbage.
parse_size() {
  local v=${1%B}
  v=${v%i}
  [[ $v =~ ^[0-9]+(\.[0-9]+)?[KMGTP]?$ ]] || return 1
  numfmt --from=iec "$v"
}

# parse_si_size <"715.5MB" | "0B" | "12kB"> -> bytes (decimal units, as docker prints).
parse_si_size() {
  local v=${1%B}
  v=${v/k/K}
  [[ $v =~ ^[0-9]+(\.[0-9]+)?[KMGTP]?$ ]] || return 1
  numfmt --from=si "$v"
}

# bytes_of <path>... -> total allocated bytes of the paths that exist.
# One du call, so hard links shared between the paths count once.
bytes_of() {
  local p existing=()
  for p in "$@"; do
    [[ -e $p || -L $p ]] && existing+=("$p")
  done
  ((${#existing[@]})) || {
    echo 0
    return
  }
  du -s -c -B1 -x -- "${existing[@]}" 2>/dev/null | awk 'END { print $1 + 0 }'
}

# sum: add up integers, one per line.
sum() { awk '{ s += $1 } END { printf "%d\n", s }'; }
