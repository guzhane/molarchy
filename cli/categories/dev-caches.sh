# shellcheck shell=bash
# Package manager and build tool caches (SPEC §7.4). Everything here is
# rebuilt on demand. A tool's own clean command is preferred when it is
# installed, since it knows about its locks.
#
# The pnpm content store is left out on purpose: projects hard-link into it and
# `pnpm store prune` frees only unreferenced packages, an amount we can't
# measure up front. It belongs to a future --deep level (SPEC §15).

CATEGORY_ID=dev-caches
CATEGORY_LABEL="Dev tool caches"
CATEGORY_GROUP=developer
CATEGORY_ORDER=80

# label<TAB>path, one per cache location.
dev_cache_entries() {
  local cache=${XDG_CACHE_HOME:-$HOME/.cache} p
  printf '%s\t%s\n' \
    npm "$HOME/.npm/_cacache" \
    pnpm "$cache/pnpm" \
    yarn "$cache/yarn" \
    bun "$HOME/.bun/install/cache" \
    bun "$cache/bun" \
    pip "$cache/pip" \
    cargo "$HOME/.cargo/registry/cache" \
    cargo "$HOME/.cargo/git/db" \
    gradle "$HOME/.gradle/caches" \
    node-gyp "$cache/node-gyp" \
    typescript "$cache/typescript" \
    deno "$cache/deno" \
    composer "$cache/composer" \
    mise "$cache/mise"

  # Resolved from env and the tools' documented defaults, never by running
  # them: `go env` alone writes telemetry files, and a scan must not write.
  printf '%s\t%s\n' uv "${UV_CACHE_DIR:-$cache/uv}"
  printf '%s\t%s\n' go "${GOCACHE:-$cache/go-build}"
}

# label<TAB>path: sized and named in the note, never cleaned (SPEC §7.4). Maven
# repositories often hold artifacts nothing can fetch again, and models are
# expensive to download twice.
dev_cache_kept() {
  printf '%s\t%s\n' \
    maven "$HOME/.m2/repository" \
    huggingface "${HF_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/huggingface}"
}

category_detect() {
  local label path
  while IFS=$'\t' read -r label path; do
    [[ -d $path ]] && return 0
  done < <(dev_cache_entries 2>/dev/null)
  REASON="no known dev caches"
  return 1
}

category_scan() {
  local label path
  while IFS=$'\t' read -r label path; do
    [[ $path == /* && -d $path ]] || continue
    if [[ $label == gradle ]] && process_running java && pgrep -u "$EUID" -f GradleDaemon >/dev/null; then
      continue
    fi
    add_item "$path" "$label"
  done < <(dev_cache_entries)
  NOTE=$(top_labels 3)

  local bytes kept=''
  while IFS=$'\t' read -r label path; do
    [[ $path == /* && -d $path ]] || continue
    bytes=$(bytes_of "$path")
    ((bytes > 0)) && kept+="${kept:+, }$label $(human "$bytes")"
  done < <(dev_cache_kept)
  [[ -z $kept ]] || NOTE+="${NOTE:+; }kept: $kept"
}

# clean_one <label> <path>
clean_one() {
  local label=$1 path=$2
  local tool=()
  case $label in
    npm) tool=(npm cache clean --force) ;;
    yarn) tool=(yarn cache clean) ;;
    uv) tool=(uv cache clean) ;;
    pip) tool=(pip cache purge) ;;
    go) tool=(go clean -cache) ;;
    mise) tool=(mise cache clear) ;;
  esac
  # A failing tool is reported, not papered over by deleting behind its back.
  if ((${#tool[@]})) && has "${tool[0]}"; then
    run_tool "$label" "${tool[@]}"
    return
  fi
  safe_remove "$path"
}

category_clean() {
  local item bytes path label rc=0
  for item in "${ITEMS[@]}"; do
    IFS=$'\t' read -r bytes path label <<<"$item"
    clean_one "$label" "$path" || rc=1
  done
  return $rc
}
