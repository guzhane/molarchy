# shellcheck shell=bash
# molarchy completion (SPEC §9.10): print the completion script for a shell.

cmd_completion() {
  local shell=${1:-} file
  case $shell in
    fish) file=molarchy.fish ;;
    bash) file=molarchy.bash ;;
    zsh) file=_molarchy ;;
    -h | --help | '')
      cat <<'USAGE'
Usage: molarchy completion <fish|bash|zsh>

  fish:  molarchy completion fish > ~/.config/fish/completions/molarchy.fish
  bash:  molarchy completion bash > ~/.local/share/bash-completion/completions/molarchy
  zsh:   molarchy completion zsh > ~/.zfunc/_molarchy   (with ~/.zfunc in $fpath)

The AUR package installs all three for you.
USAGE
      [[ -n $shell ]] || return "$EXIT_USAGE"
      return 0
      ;;
    *) die "$EXIT_USAGE" "completion: unknown shell '$shell' (fish, bash, zsh)" ;;
  esac
  cat -- "$BASE_DIR/completions/$file"
}
