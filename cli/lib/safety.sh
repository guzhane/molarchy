# shellcheck shell=bash
# The only place molarchy deletes anything (SPEC §6). Categories and commands
# call safe_remove / safe_trash; a test fails the build on any other `rm`.

SYSTEM_DIRS=(/usr /etc /boot /efi /opt /srv /proc /sys /dev /bin /sbin /lib /lib64)

# safety_check <path>: prints the refusal reason and returns 1 when unsafe.
safety_check() {
  local path=$1 dir

  if [[ $path != /* || $path == *$'\n'* ]]; then
    echo "not an absolute single-line path"
    return 1
  fi
  if [[ $path != "$(realpath -sm -- "$path")" ]]; then
    echo "path is not normalised"
    return 1
  fi
  if [[ $path == / || $path == "$HOME" || $(dirname -- "$path") == / ]]; then
    echo "refusing a top-level path"
    return 1
  fi
  for dir in "${SYSTEM_DIRS[@]}"; do
    if [[ $path == "$dir" || $path == "$dir"/* ]]; then
      echo "inside system directory $dir"
      return 1
    fi
  done
  if whitelist_protects "$path"; then
    echo "whitelisted"
    return 1
  fi
  if [[ $path != "$HOME"/* && $path != /var/tmp/* ]] && has pacman &&
    pacman -Qoq -- "$path" >/dev/null 2>&1; then
    echo "owned by a package"
    return 1
  fi
  if [[ ! -L $path ]] && [[ $(stat -c %u -- "$path" 2>/dev/null) != "$EUID" ]]; then
    echo "not owned by the current user"
    return 1
  fi
  return 0
}

# _safe_delete <remove|trash> <path>
# Returns 0 when removed, skipped by the whitelist, or already gone;
# 1 when the path was refused or the delete failed.
_safe_delete() {
  local action=$1 path=$2 reason bytes err child rc=0

  # Interrupted: nothing new is started.
  interrupted && return 1
  [[ -e $path || -L $path ]] || return 0

  if ! reason=$(safety_check "$path"); then
    debug "skip $path: $reason"
    oplog_write "$action" "$path" 0 skipped "$reason"
    [[ $reason == whitelisted ]] && return 0
    warn "skipped $path: $reason"
    return 1
  fi

  # Something inside is protected: clean around it.
  if [[ -d $path && ! -L $path ]] && whitelist_has_descendant "$path"; then
    debug "shrinking around whitelisted entries in $path"
    while IFS= read -r -d '' child; do
      _safe_delete "$action" "$child" || rc=1
    done < <(find -P "$path" -mindepth 1 -maxdepth 1 -print0)
    return $rc
  fi

  bytes=$(bytes_of "$path")
  if dry_run; then
    debug "dry run: would $action $path ($bytes bytes)"
    return 0
  fi

  # From here to the log line is one item: Ctrl-C waits for it (SPEC §13).
  critical_begin
  if [[ $action == trash ]]; then
    err=$(uninterrupted gio trash -- "$path" 2>&1)
  else
    err=$(uninterrupted rm -rf --one-file-system -- "$path" 2>&1)
  fi
  # shellcheck disable=SC2181
  if [[ $? -eq 0 && ! -e $path && ! -L $path ]]; then
    oplog_write "$action" "$path" "$bytes" ok
    critical_end
    return 0
  fi
  oplog_write "$action" "$path" "$bytes" failed "${err:-could not delete}"
  warn "could not $action $path: ${err:-unknown error}"
  critical_end
  return 1
}

safe_remove() { _safe_delete remove "$1"; }
safe_trash() { _safe_delete trash "$1"; }

# safe_remove_contents <dir>: empty a directory but keep it.
safe_remove_contents() {
  local dir=$1 child rc=0
  [[ -d $dir && ! -L $dir ]] || return 0
  while IFS= read -r -d '' child; do
    safe_remove "$child" || rc=1
  done < <(find -P "$dir" -mindepth 1 -maxdepth 1 -print0)
  return $rc
}

# run_tool <label> <command...>: run a tool's own clean command, logged.
run_tool() {
  local label=$1 out
  shift
  if dry_run; then
    debug "dry run: would run $*"
    return 0
  fi
  interrupted && return 1
  critical_begin
  if out=$(uninterrupted "$@" 2>&1); then
    oplog_write exec "$*" 0 ok
    critical_end
    return 0
  fi
  oplog_write exec "$*" 0 failed "$(tail -n1 <<<"$out")"
  warn "$label: '$*' failed: $(tail -n1 <<<"$out")"
  critical_end
  return 1
}
