# shellcheck shell=bash
# Browsers downloaded by test tooling. Playwright and Puppeteer fetch them
# again on the next run that needs them.

CATEGORY_ID=browser-binaries
CATEGORY_LABEL="Browser binaries"
CATEGORY_GROUP=developer
CATEGORY_ORDER=85

binary_roots() {
  local cache=${XDG_CACHE_HOME:-$HOME/.cache}
  printf '%s\t%s\n' playwright "$cache/ms-playwright" puppeteer "$cache/puppeteer"
}

category_detect() {
  local label path
  while IFS=$'\t' read -r label path; do
    [[ -d $path ]] && return 0
  done < <(binary_roots 2>/dev/null)
  REASON="no Playwright or Puppeteer browsers"
  return 1
}

category_scan() {
  local label path
  while IFS=$'\t' read -r label path; do
    add_children "$path" "$label"
  done < <(binary_roots)
  NOTE=$(top_labels 2)
}

category_clean() { remove_items; }
