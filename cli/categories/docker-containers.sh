# shellcheck shell=bash
# Stopped Docker containers that hold disk space. A stopped container is often
# a compose stack that is merely down, and its writable layer can hold work,
# so: unticked by default and picked container by container. Running
# containers and volumes are never touched.

CATEGORY_ID=docker-containers
CATEGORY_LABEL="Stopped containers"
CATEGORY_GROUP=developer
CATEGORY_DEFAULT_SELECTED=0
CATEGORY_REVIEW=1
CATEGORY_ORDER=95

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
  local id name size bytes
  while IFS=$'\t' read -r id name size; do
    [[ $id =~ ^[0-9a-f]+$ ]] || continue
    # "4.1kB (virtual 381MB)": the writable layer is what removal frees.
    bytes=$(parse_si_size "${size%% *}") || continue
    add_item_bytes "$bytes" "docker:container:$id" "$name"
  done < <(timeout 20 docker ps -a --size --filter status=exited --filter status=created \
    --filter status=dead --format '{{.ID}}\t{{.Names}}\t{{.Size}}' 2>/dev/null)
  NOTE="${#ITEMS[@]} containers; volumes kept"
}

category_clean() {
  local item bytes path label id out total=0 rc=0
  if dry_run; then
    BYTES_FREED=${BYTES:-0}
    return 0
  fi
  for item in "${ITEMS[@]}"; do
    IFS=$'\t' read -r bytes path label <<<"$item"
    id=${path##*:}
    # No -f: docker refuses a container that was started since the scan.
    interrupted && {
      rc=1
      break
    }
    if out=$(uninterrupted docker container rm "$id" 2>&1); then
      oplog_write exec "docker container rm $id ($label)" "$bytes" ok
      total=$((total + bytes))
    else
      oplog_write exec "docker container rm $id ($label)" 0 failed "$(tail -n1 <<<"$out")"
      warn "could not remove container $label: $(tail -n1 <<<"$out")"
      rc=1
    fi
  done
  BYTES_FREED=$total
  return $rc
}
