#!/usr/bin/env bats
# Structural rules that keep deletion auditable (SPEC §6).

setup() {
  load ../helpers
}

@test "nothing outside lib/safety.sh calls rm (except marked temp cleanup)" {
  run grep -rnE '(^|[^[:alnum:]_-])rm[[:space:]]+-' "$REPO_DIR/cli" \
    --exclude=safety.sh
  hits=$(grep -v '# safety: own temp dir' <<<"$output" || true)
  if [ -n "$hits" ]; then
    echo "$hits"
    false
  fi
}

@test "every category declares the contract" {
  for f in "$REPO_DIR"/cli/categories/*.sh; do
    id=$(basename "$f" .sh)
    grep -q "^CATEGORY_ID=$id\$" "$f" || { echo "$f: CATEGORY_ID must be $id"; false; }
    grep -q '^CATEGORY_LABEL=' "$f" || { echo "$f: no label"; false; }
    grep -qE '^CATEGORY_GROUP=(system|developer|desktop)$' "$f" || { echo "$f: bad group"; false; }
    for fn in category_detect category_scan category_clean; do
      grep -q "^$fn()" "$f" || { echo "$f: missing $fn"; false; }
    done
  done
}
