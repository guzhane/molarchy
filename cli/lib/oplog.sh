# shellcheck shell=bash
# Operations log (SPEC §8.3): JSON Lines, appended, rotated at 5 MiB.
# Dry runs and MOLARCHY_NO_OPLOG=1 never write.

OPLOG_ROTATE_BYTES=$((5 * 1024 * 1024))

# oplog_write <action> <target> <bytes> <result> [reason]
oplog_write() {
  dry_run && return 0
  [[ ${MOLARCHY_NO_OPLOG:-0} == 1 ]] && return 0

  local line size
  line=$(jq -nc \
    --arg ts "$(now_iso)" \
    --arg run "${MOLARCHY_RUN_ID:-}" \
    --arg cmd "${MOLARCHY_CMD:-}" \
    --arg category "${CATEGORY_ID:-}" \
    --arg action "$1" --arg target "$2" --argjson bytes "${3:-0}" \
    --arg result "$4" --arg reason "${5:-}" \
    '{ts: $ts, run: $run, cmd: $cmd, category: $category,
      action: $action, target: $target, bytes: $bytes, result: $result, reason: $reason}
     | with_entries(select(.value != ""))')

  (
    umask 077
    mkdir -p "$STATE_DIR"
    exec 8>>"$OPLOG_FILE.lock"
    flock 8
    size=$(stat -c %s "$OPLOG_FILE" 2>/dev/null || echo 0)
    ((size < OPLOG_ROTATE_BYTES)) || mv -f -- "$OPLOG_FILE" "$OPLOG_FILE.1"
    printf '%s\n' "$line" >>"$OPLOG_FILE"
  )
}
