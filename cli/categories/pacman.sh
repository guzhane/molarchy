# shellcheck shell=bash
# Old package versions and packages that are no longer installed, in pacman's
# cache. Omarchy's updater already keeps 2 versions; this keeps pacman_keep
# (default 1) and drops uninstalled packages entirely.

CATEGORY_ID=pacman
CATEGORY_LABEL="Pacman package cache"
CATEGORY_GROUP=system
CATEGORY_ROOT=1
CATEGORY_ORDER=10

# paccache_dry <args...> -> "<candidates> <bytes>"
paccache_dry() {
  paccache -d "$@" 2>/dev/null | sed -n \
    's/.*finished dry run: \([0-9]*\) candidates (disk space saved: \([0-9.]*\) \([KMGTP]\?\)i\?B).*/\1 \2\3/p' |
    {
      read -r n size || {
        echo "0 0"
        return
      }
      echo "$n $(numfmt --from=iec "$size")"
    }
}

category_detect() {
  has paccache && return 0
  REASON="needs pacman-contrib (paccache)"
  return 1
}

category_scan() {
  local keep ukeep n1 b1 n2 b2
  keep=$(cfg pacman_keep)
  ukeep=$(cfg pacman_uninstalled_keep)
  read -r n1 b1 < <(paccache_dry -k "$keep")
  read -r n2 b2 < <(paccache_dry -u -k "$ukeep")
  add_item_bytes "$b1" "pacman:old-versions" "old versions"
  add_item_bytes "$b2" "pacman:uninstalled" "uninstalled"
  NOTE="$((n1 + n2)) packages; keeps $keep"
}

category_clean() { root_run pacman-prune "$(cfg pacman_keep)" "$(cfg pacman_uninstalled_keep)"; }
