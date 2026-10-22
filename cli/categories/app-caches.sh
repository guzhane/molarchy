# shellcheck shell=bash
# Desktop caches that regenerate silently: thumbnails, GPU shader caches and
# the fontconfig cache.

CATEGORY_ID=app-caches
CATEGORY_LABEL="Thumbnails and shaders"
CATEGORY_GROUP=desktop
CATEGORY_ORDER=120

app_cache_globs() {
  local c=${XDG_CACHE_HOME:-$HOME/.cache}
  printf '%s\t%s\n' \
    thumbnails "$c/thumbnails" \
    shaders "$c/mesa_shader_cache*" \
    shaders "$c/qtshadercache*" \
    shaders "$c/nvidia/GLCache" \
    shaders "$c/radv_builtin_shaders*" \
    fontconfig "$c/fontconfig"
}

category_detect() { return 0; }

category_scan() {
  local label glob path
  while IFS=$'\t' read -r label glob; do
    while IFS= read -r path; do
      add_item "$path" "$label"
    done < <(glob_paths "$glob")
  done < <(app_cache_globs)
  NOTE=$(top_labels 3)
}

category_clean() { remove_items; }
