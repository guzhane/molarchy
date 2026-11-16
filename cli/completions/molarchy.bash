# bash completion for molarchy

_molarchy() {
  local cur prev cmd='' word i
  local commands="check clean scan purge installer uninstall optimize analyze status history completion update remove version"
  local globals="-n --dry-run -y --yes --json --debug -q --quiet --no-color -h --help"
  cur=${COMP_WORDS[COMP_CWORD]}
  prev=${COMP_WORDS[COMP_CWORD - 1]}

  for ((i = 1; i < COMP_CWORD; i++)); do
    word=${COMP_WORDS[i]}
    if [[ $word != -* && " $commands " == *" $word "* ]]; then
      cmd=$word
      break
    fi
  done

  # Comma-separated id lists: complete the part after the last comma.
  _molarchy_ids() {
    local ids=$1 head=''
    [[ $cur == *,* ]] && head=${cur%,*},
    mapfile -t COMPREPLY < <(compgen -P "$head" -W "$ids" -- "${cur##*,}")
    compopt -o nospace 2>/dev/null || true
  }

  case $cmd in
    '')
      mapfile -t COMPREPLY < <(compgen -W "$commands $globals" -- "$cur")
      return
      ;;
    clean)
      case $prev in
        --only | --except)
          _molarchy_ids "$(molarchy clean --list 2>/dev/null | awk '{ print $1 }')"
          return
          ;;
        --whitelist)
          mapfile -t COMPREPLY < <(compgen -W "edit list add rm" -- "$cur")
          return
          ;;
        add | rm)
          mapfile -t COMPREPLY < <(compgen -f -- "$cur")
          return
          ;;
      esac
      mapfile -t COMPREPLY < <(compgen -W "--only --except --verbose --list --whitelist $globals" -- "$cur")
      ;;
    scan) mapfile -t COMPREPLY < <(compgen -W "--verbose $globals" -- "$cur") ;;
    purge)
      if [[ $cur == -* ]]; then
        mapfile -t COMPREPLY < <(compgen -W "--days --all --paths $globals" -- "$cur")
      else
        mapfile -t COMPREPLY < <(compgen -d -- "$cur")
      fi
      ;;
    check | installer | update | remove) mapfile -t COMPREPLY < <(compgen -W "$globals" -- "$cur") ;;
    uninstall)
      if [[ $cur == -* ]]; then
        mapfile -t COMPREPLY < <(compgen -W "--with-data --permanent --list $globals" -- "$cur")
      else
        local IFS=$'\n'
        mapfile -t COMPREPLY < <(compgen -W "$(molarchy uninstall --list --json 2>/dev/null | jq -r '.[].id' 2>/dev/null)" -- "$cur")
      fi
      ;;
    optimize)
      if [[ $prev == --only ]]; then
        _molarchy_ids "$(molarchy optimize --list 2>/dev/null | awk '{ print $1 }')"
        return
      fi
      mapfile -t COMPREPLY < <(compgen -W "--only --list $globals" -- "$cur")
      ;;
    analyze)
      if [[ $cur == -* ]]; then
        mapfile -t COMPREPLY < <(compgen -W "--json --depth --all-mounts" -- "$cur")
      else
        mapfile -t COMPREPLY < <(compgen -d -- "$cur")
      fi
      ;;
    status) mapfile -t COMPREPLY < <(compgen -W "--json --watch --interval" -- "$cur") ;;
    history)
      case $prev in
        --cmd) mapfile -t COMPREPLY < <(compgen -W "clean purge installer uninstall optimize analyze" -- "$cur") ;;
        --since) mapfile -t COMPREPLY < <(compgen -W "24h 7d 30d" -- "$cur") ;;
        *) mapfile -t COMPREPLY < <(compgen -W "--json --since --cmd" -- "$cur") ;;
      esac
      ;;
    completion) mapfile -t COMPREPLY < <(compgen -W "fish bash zsh" -- "$cur") ;;
  esac
}

complete -F _molarchy molarchy
