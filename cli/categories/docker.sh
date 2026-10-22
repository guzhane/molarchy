# shellcheck shell=bash
# Docker leftovers: stopped containers, dangling images and build cache.
# Volumes are never touched, since they can hold real data.

CATEGORY_ID=docker
CATEGORY_LABEL="Docker leftovers"
CATEGORY_GROUP=developer
CATEGORY_ORDER=90

category_detect() {
  if ! has docker; then
    REASON="docker not installed"
    return 1
  fi
  if ! timeout 5 docker info >/dev/null 2>&1; then
    REASON="docker daemon not reachable"
    return 1
  fi
}

category_scan() {
  local type reclaimable bytes
  while IFS=$'\t' read -r type reclaimable; do
    [[ $type == "Local Volumes" ]] && continue
    bytes=$(parse_si_size "${reclaimable%% *}") || continue
    add_item_bytes "$bytes" "docker:${type,,}" "$type"
  done < <(timeout 10 docker system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null)
  # docker counts every unused image; prune only removes dangling ones.
  NOTE="up to; volumes kept"
}

# reclaimed <prune output>: bytes from "Total reclaimed space: 1.2GB".
reclaimed() {
  local v
  v=$(sed -n 's/^Total reclaimed space: *//p' <<<"$1" | tail -n1)
  parse_si_size "${v:-0B}" || echo 0
}

category_clean() {
  local out total=0 rc=0 what
  if dry_run; then
    BYTES_FREED=${BYTES:-0}
    return 0
  fi
  for what in container image builder; do
    if out=$(docker "$what" prune -f 2>&1); then
      oplog_write exec "docker $what prune -f" "$(reclaimed "$out")" ok
      total=$((total + $(reclaimed "$out")))
    else
      oplog_write exec "docker $what prune -f" 0 failed "$(tail -n1 <<<"$out")"
      warn "docker $what prune failed: $(tail -n1 <<<"$out")"
      rc=1
    fi
  done
  BYTES_FREED=$total
  return $rc
}
