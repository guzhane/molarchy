# shellcheck shell=bash
# Flatpak runtimes no installed app uses any more. flatpak has no dry run for
# --unused, so the scan estimates read-only: a runtime is unused when no app's
# runtime is it or a parent of it (extensions like .GL.default and .Locale
# follow their platform). The clean leaves the real decision to flatpak.

CATEGORY_ID=flatpak
CATEGORY_LABEL="Unused Flatpak runtimes"
CATEGORY_GROUP=desktop
CATEGORY_ORDER=125

category_detect() {
  has flatpak && return 0
  REASON="flatpak not installed"
  return 1
}

category_scan() {
  local ref size used
  used=$(flatpak list --app --columns=runtime 2>/dev/null | cut -d/ -f1 | sort -u)
  while IFS=$'\t' read -r ref size; do
    [[ -n $ref ]] || continue
    local id=${ref%%/*} in_use=0 u
    while IFS= read -r u; do
      [[ -n $u && ($id == "$u" || $id == "$u".*) ]] && in_use=1 && break
    done <<<"$used"
    ((in_use)) && continue
    add_item_bytes "$(parse_si_size "${size// /}" 2>/dev/null || echo 0)" "flatpak:$ref" "$id"
  done < <(flatpak list --runtime --columns=ref,size 2>/dev/null)
  NOTE="about; ${#ITEMS[@]} runtimes"
}

category_clean() {
  if dry_run; then
    BYTES_FREED=${BYTES:-0}
    return 0
  fi
  local before
  before=$BYTES
  # flatpak computes "unused" itself, including SDKs and pinned refs.
  run_tool flatpak flatpak uninstall --unused -y --noninteractive || return 1
  BYTES_FREED=$before
}
