# shellcheck shell=bash
# molarchy update (SPEC §9.10): the only command allowed to use the network,
# and only through the tool that installed molarchy in the first place.

cmd_update() {
  case ${1:-} in
    -h | --help)
      echo "Usage: molarchy update [-n]"
      return 0
      ;;
    ?*) die "$EXIT_USAGE" "update: unknown option '$1'" ;;
  esac

  local helper checkout=${BASE_DIR%/*}
  if has pacman && pacman -Qoq -- "$SELF" >/dev/null 2>&1; then
    for helper in yay paru; do
      has "$helper" || continue
      say "Installed as a package: $helper -S molarchy"
      dry_run || "$helper" -S molarchy
      return
    done
    say "Installed as a package, but neither yay nor paru is here. Update it the way you installed it."
  elif [[ $BASE_DIR != /usr/* ]] && git -C "$checkout" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    say "Git checkout at $checkout: git pull --ff-only"
    dry_run && return 0
    git -C "$checkout" pull --ff-only || die "$EXIT_ERROR" "git pull failed; update $checkout by hand"
    if has go; then
      (cd "$checkout" && go build -trimpath -ldflags "-s -w" -o cli/bin/ ./cmd/...) ||
        warn "could not rebuild analyze and status; run 'mise run build' in $checkout"
    else
      warn "go not found: analyze and status were not rebuilt"
    fi
    if [[ -d ${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/guzhane.molarchy ]] && has omarchy-plugin-update; then
      say "Update the bar widget with: omarchy plugin update guzhane.molarchy"
    fi
  else
    say "molarchy at $SELF was not installed from the AUR or a git checkout."
    say "Get the current version from https://github.com/guzhane/molarchy"
  fi
}
