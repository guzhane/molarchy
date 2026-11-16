# shellcheck shell=bash
# molarchy remove (SPEC §9.10): delete molarchy's own config, cache and log,
# then say how to remove the program. It never removes the package itself.

cmd_remove() {
  case ${1:-} in
    -h | --help)
      echo "Usage: molarchy remove [-n] [-y]"
      return 0
      ;;
    ?*) die "$EXIT_USAGE" "remove: unknown option '$1'" ;;
  esac

  local dir dirs=()
  for dir in "$CONFIG_DIR" "$CACHE_DIR" "$STATE_DIR"; do
    [[ -e $dir ]] && dirs+=("$dir")
  done

  if ((${#dirs[@]})); then
    say "molarchy keeps its settings, whitelist, last scan and deletion log here:"
    for dir in "${dirs[@]}"; do say "  $(printf '%10s' "$(human "$(bytes_of "$dir")")")  ${dir/#$HOME/\~}"; done
    if dry_run || { ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; }; then
      dry_run || warn "not a terminal: nothing was deleted (pass --yes)"
    else
      if [[ ${ASSUME_YES:-0} != 1 ]]; then
        gum confirm "Delete these folders?" || exit "$EXIT_CANCELLED"
      fi
      # Logging the deletion would put the log right back.
      export MOLARCHY_NO_OPLOG=1
      local failed=0
      for dir in "${dirs[@]}"; do safe_remove "$dir" || failed=1; done
      ((failed == 0)) || return "$EXIT_PARTIAL"
      say "Deleted."
    fi
  else
    say "molarchy has no config, cache or log on this account."
  fi

  say ""
  say "To remove the program itself:"
  if has pacman && pacman -Qoq -- "$SELF" >/dev/null 2>&1; then
    say "  sudo pacman -Rns molarchy"
  else
    say "  delete ${BASE_DIR%/*} and any symlink to $SELF"
  fi
  if [[ -d ${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/guzhane.molarchy ]]; then
    say "  omarchy plugin remove guzhane.molarchy"
  fi
}
