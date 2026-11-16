# shellcheck shell=bash
# Docker leftovers: dangling images and build cache, both rebuilt on demand.
# Stopped containers have their own category (docker-containers), since they
# can hold work. Volumes are never touched, since they can hold real data.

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
  local size bytes total=0 type reclaimable
  # Only dangling images: that is all `docker image prune` removes. The
  # "reclaimable" figure of `docker system df` also counts tagged images no
  # container uses, which a clean would never free.
  while IFS= read -r size; do
    bytes=$(parse_si_size "$size") || continue
    total=$((total + bytes))
  done < <(timeout 10 docker images --filter dangling=true --format '{{.Size}}' 2>/dev/null)
  add_item_bytes "$total" "docker:images" "Dangling images"

  while IFS=$'\t' read -r type reclaimable; do
    [[ $type == "Build Cache" ]] || continue
    bytes=$(parse_si_size "${reclaimable%% *}") || continue
    add_item_bytes "$bytes" "docker:build cache" "Build cache"
  done < <(timeout 10 docker system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null)
  # Images share layers and the builder keeps what it still uses.
  NOTE="up to; containers and volumes kept"
}

# reclaimed <prune output>: bytes from "Total reclaimed space: 1.2GB", or from
# the "Total:  1.2GB" that closes the table buildx prints for a builder prune.
reclaimed() {
  local v
  v=$(sed -n 's/^Total\( reclaimed space\)\?:[[:space:]]*//p' <<<"$1" | tail -n1)
  parse_si_size "${v:-0B}" || echo 0
}

# docker_size <type>: what `docker system df` says images or the build cache
# take up right now.
docker_size() {
  local type size
  while IFS=$'\t' read -r type size; do
    [[ $type == "$1" ]] || continue
    parse_si_size "$size" || echo 0
    return
  done < <(timeout 10 docker system df --format '{{.Type}}\t{{.Size}}' 2>/dev/null)
  echo 0
}

category_clean() {
  local out total=0 rc=0 what type before bytes measured
  if dry_run; then
    BYTES_FREED=${BYTES:-0}
    return 0
  fi
  for what in image builder; do
    interrupted && {
      rc=1
      break
    }
    type=Images
    [[ $what == builder ]] && type="Build Cache"
    before=$(docker_size "$type")
    if out=$(uninterrupted docker "$what" prune -f 2>&1); then
      # The wording of prune's summary has changed between docker versions,
      # so an unreadable or zero figure is checked against the disk usage.
      bytes=$(reclaimed "$out")
      if ((bytes == 0)); then
        measured=$((before - $(docker_size "$type")))
        ((measured > 0)) && bytes=$measured
      fi
      oplog_write exec "docker $what prune -f" "$bytes" ok
      total=$((total + bytes))
    else
      oplog_write exec "docker $what prune -f" 0 failed "$(tail -n1 <<<"$out")"
      warn "docker $what prune failed: $(tail -n1 <<<"$out")"
      rc=1
    fi
  done
  BYTES_FREED=$total
  return $rc
}
