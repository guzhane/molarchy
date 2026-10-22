# shellcheck shell=bash
# Systemd journal beyond the journal_max cap (default 200M).

CATEGORY_ID=journal
CATEGORY_LABEL="Systemd journal"
CATEGORY_GROUP=system
CATEGORY_ROOT=1
CATEGORY_ORDER=30

category_detect() {
  has journalctl && return 0
  REASON="journalctl not found"
  return 1
}

category_scan() {
  local used max
  used=$(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGTP]?B?' | head -n1)
  used=$(parse_size "${used:-0}" 2>/dev/null || echo 0)
  max=$(parse_size "$(cfg journal_max)")
  ((used > max)) && add_item_bytes $((used - max)) "journal:archived" "archived journals"
  NOTE="keeps $(cfg journal_max)"
}

category_clean() { root_run journal-vacuum "$(cfg journal_max)"; }
