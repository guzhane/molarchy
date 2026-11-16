# shellcheck shell=bash
# molarchy optimize (SPEC §9.6): bounded maintenance. Every task either runs,
# is skipped with a reason, or fails with one; none of them deletes user files.
#
# A task is a row in OPT_TASKS and two functions:
#   opt_<id>_detect   return 1 and set REASON when the task doesn't apply
#   opt_<id>_run      set DETAIL; return 1 (failed) or 2 (skipped) with REASON
# Root work goes through molarchy-root, asked for only when a task gets there.

# id | needs root | label | what it does (shown in the checklist and --list)
OPT_TASKS=(
  "trim|1|Trim SSDs|Tells your SSDs which blocks are free, which keeps writes fast"
  "memory|1|Memory caches|Drops the file cache and compacts RAM. Apps re-read files from disk afterwards"
  "btrfs-scrub|0|Btrfs scrub|Shows when your data was last verified against its checksums. Offers to start a scrub"
  "btrfs-alloc|0|Btrfs allocation|Checks that btrfs is not running out of metadata or unallocated space"
  "dns-flush|0|DNS cache|Forgets cached DNS lookups. Fixes sites resolving to old or wrong addresses"
  "font-cache|0|Font cache|Rebuilds the list of installed fonts. Fixes missing or outdated fonts"
  "desktop-db|0|Desktop database|Rebuilds the app launcher's index of your own launcher entries"
  "icon-cache|0|Icon caches|Rebuilds the icon caches of themes in your home folder"
  "mime-db|0|MIME database|Rebuilds your own file type associations"
  "failed-units|0|Failed units|Lists systemd services that failed. Changes nothing"
  "smart|1|Disk health (SMART)|Asks every disk for its own health verdict. Changes nothing"
  "docker|0|Docker|Reports what Docker could prune and how many volumes are unused. Changes nothing"
  "pacman-db|0|Pacman database|Counts unmerged .pacnew and .pacsave config files. Offers to remove a stale lock"
)

optimize_usage() {
  cat <<'EOF'
Usage: molarchy optimize [-n] [-y] [--json] [--only id,...]
       molarchy optimize --list

Runs maintenance tasks one after another: fstrim, dropping memory caches,
btrfs checks, DNS flush, font, desktop, icon and MIME cache rebuilds, failed
units, SMART, a Docker report and pacman database checks. Tasks that don't apply are skipped with the reason.
On a terminal you first tick the tasks to run; --yes runs them all.
--list explains each task.
EOF
}

REASON='' DETAIL=''
OPT_ROOT=0 # 0 not asked yet, 1 granted, -1 refused

# opt_root <task-id>: run a root task through the helper; DETAIL from its JSON.
opt_root() {
  local out line
  if ((OPT_ROOT == 0)); then
    if root_auth; then OPT_ROOT=1; else OPT_ROOT=-1; fi
  fi
  if ((OPT_ROOT != 1)); then
    REASON="root not granted"
    return 2
  fi
  out=$(root_helper optimize "$1" 2>&1)
  line=$(grep '^{' <<<"$out" | tail -n1)
  DETAIL=$(jq -r '.detail // empty' <<<"$line" 2>/dev/null)
  if [[ $(jq -r '.ok // false' <<<"$line" 2>/dev/null) == true ]]; then
    oplog_write root "optimize $1" 0 ok
    return 0
  fi
  REASON=$(jq -r '.error // empty' <<<"$line" 2>/dev/null)
  REASON=${REASON:-$(tail -n1 <<<"$out")}
  oplog_write root "optimize $1" 0 failed "$REASON"
  return 1
}

# opt_tool <command...>: run a user-level tool; its last line is the REASON on failure.
opt_tool() {
  local out
  if out=$("$@" 2>&1); then
    oplog_write exec "$*" 0 ok
    return 0
  fi
  REASON=$(tail -n1 <<<"$out")
  REASON=${REASON:-"$1 failed"}
  oplog_write exec "$*" 0 failed "$REASON"
  return 1
}

# opt_offer <question>: yes with --yes, a prompt on a terminal, otherwise no.
opt_offer() {
  [[ ${ASSUME_YES:-0} == 1 ]] && return 0
  interactive && gum confirm "$1"
}

# no <reason>: for detect functions.
no() {
  REASON=$1
  return 1
}

root_is_btrfs() { has btrfs && [[ $(findmnt -no FSTYPE / 2>/dev/null) == btrfs ]]; }

# --- tasks ----------------------------------------------------------------------

opt_trim_detect() {
  has fstrim || no "fstrim not found" || return 1
  lsblk -dno ROTA 2>/dev/null | grep -q '^ *0$' || no "no SSD" || return 1
  ! systemctl is-active --quiet fstrim.timer 2>/dev/null || no "fstrim.timer already does this weekly"
}
opt_trim_run() { opt_root trim; }

# Drops the page cache and compacts memory. Linux hands cache back on its own
# when programs need it, so this mostly helps before something memory-hungry.
opt_memory_detect() { [[ -r /proc/meminfo ]] || no "no /proc/meminfo"; }
opt_memory_run() { opt_root memory; }

opt_btrfs_scrub_detect() { root_is_btrfs || no "root is not btrfs"; }
opt_btrfs_scrub_run() {
  local started days was
  started=$(btrfs scrub status / 2>/dev/null | sed -n 's/^Scrub started: *//p')
  if [[ -n $started ]] && started=$(date -d "$started" +%s 2>/dev/null); then
    days=$((($(date +%s) - started) / 86400))
    DETAIL="last scrub $days days ago"
    ((days <= 30)) && return 0
  else
    DETAIL="never scrubbed"
  fi
  was=$DETAIL
  if dry_run; then
    DETAIL="$was; would offer to start one"
  elif opt_offer "Btrfs: $was. Start a scrub now? It runs in the background."; then
    opt_root btrfs-scrub || return
    DETAIL="$was; scrub started"
  else
    DETAIL="$was; start one with: sudo btrfs scrub start /"
  fi
}

opt_btrfs_alloc_detect() { root_is_btrfs || no "root is not btrfs"; }
opt_btrfs_alloc_run() {
  local usage size unalloc meta_size='' meta_used='' meta_pct free_pct was
  usage=$(btrfs filesystem usage -b / 2>/dev/null)
  size=$(awk '/Device size:/ { print $3 }' <<<"$usage")
  unalloc=$(awk '/Device unallocated:/ { print $3 }' <<<"$usage")
  read -r meta_size meta_used < <(sed -n 's/^Metadata,[^:]*: *Size:\([0-9]*\), *Used:\([0-9]*\).*/\1 \2/p' <<<"$usage" | head -n1) || true
  if [[ ! $size =~ ^[1-9][0-9]*$ || ! $meta_size =~ ^[1-9][0-9]*$ || ! $unalloc =~ ^[0-9]+$ ]]; then
    REASON="could not read btrfs usage"
    return 1
  fi
  meta_pct=$((meta_used * 100 / meta_size))
  free_pct=$((unalloc * 100 / size))
  DETAIL="metadata $meta_pct% used, $free_pct% unallocated"
  ((meta_pct > 90 || free_pct < 5)) || return 0
  was=$DETAIL
  # A balance rewrites data for minutes to hours, so --yes never starts one.
  if ! dry_run && interactive &&
    gum confirm "Btrfs is tight ($was). Rebalance half-empty data chunks now? This can take a while."; then
    opt_root btrfs-balance || return
    DETAIL="$was; rebalanced"
  else
    DETAIL="$was; consider: sudo btrfs balance start -dusage=50 /"
  fi
}

opt_dns_flush_detect() {
  has resolvectl || no "resolvectl not found" || return 1
  systemctl is-active --quiet systemd-resolved 2>/dev/null || no "systemd-resolved is not running"
}
opt_dns_flush_run() { opt_tool resolvectl flush-caches; }

opt_font_cache_detect() { has fc-cache || no "fc-cache not found"; }
opt_font_cache_run() { opt_tool fc-cache -f; }

opt_desktop_db_detect() {
  has update-desktop-database || no "update-desktop-database not found" || return 1
  [[ -d ${XDG_DATA_HOME:-$HOME/.local/share}/applications ]] || no "no user applications folder"
}
opt_desktop_db_run() { opt_tool update-desktop-database "${XDG_DATA_HOME:-$HOME/.local/share}/applications"; }

user_icon_themes() {
  local dir
  for dir in "${XDG_DATA_HOME:-$HOME/.local/share}"/icons/*/ "$HOME"/.icons/*/; do
    [[ -f ${dir}index.theme ]] && printf '%s\n' "${dir%/}"
  done
  return 0
}
opt_icon_cache_detect() {
  has gtk-update-icon-cache || no "gtk-update-icon-cache not found" || return 1
  [[ -n $(user_icon_themes) ]] || no "no user icon themes"
}
opt_icon_cache_run() {
  local dir n=0
  while IFS= read -r dir; do
    opt_tool gtk-update-icon-cache -q -t -f "$dir" || return 1
    n=$((n + 1))
  done < <(user_icon_themes)
  DETAIL="$n themes"
}

opt_mime_db_detect() {
  has update-mime-database || no "update-mime-database not found" || return 1
  [[ -d ${XDG_DATA_HOME:-$HOME/.local/share}/mime/packages ]] || no "no user MIME types"
}
opt_mime_db_run() { opt_tool update-mime-database "${XDG_DATA_HOME:-$HOME/.local/share}/mime"; }

opt_failed_units_detect() { has systemctl || no "systemctl not found"; }
opt_failed_units_run() {
  local units
  units=$({
    systemctl --failed --no-legend --plain 2>/dev/null
    systemctl --user --failed --no-legend --plain 2>/dev/null
  } | awk 'NF { print $1 }' | paste -sd, - | sed 's/,/, /g')
  DETAIL=${units:-none}
}

opt_smart_detect() { has smartctl || no "smartctl not found (install smartmontools)"; }
opt_smart_run() { opt_root smart; }

# Report only: `molarchy clean` does the pruning, and volumes are never touched.
opt_docker_detect() {
  has docker || no "docker not installed" || return 1
  timeout 5 docker info >/dev/null 2>&1 || no "docker daemon not reachable"
}
opt_docker_run() {
  local total containers volumes
  # The clean categories do the sizing, so this can't disagree with them.
  total=$("$RUNNER" scan "$CATEGORIES_DIR/docker.sh" 2>/dev/null | jq '.bytes // 0' 2>/dev/null)
  containers=$(timeout 10 docker ps -aq --filter status=exited --filter status=created \
    --filter status=dead 2>/dev/null | grep -c . || true)
  volumes=$(timeout 10 docker volume ls -qf dangling=true 2>/dev/null | grep -c . || true)
  if ((${total:-0} > 0)); then
    DETAIL="up to $(human "$total") reclaimable (molarchy clean --only docker)"
  else
    DETAIL="nothing to prune"
  fi
  ((containers > 0)) && DETAIL+="; $containers stopped containers (molarchy clean --only docker-containers)"
  ((volumes > 0)) && DETAIL+="; $volumes unused volumes, kept (docker volume ls -f dangling=true)"
  return 0
}

pacman_db_lock() {
  local db
  db=$(pacman-conf DBPath 2>/dev/null | head -n1)
  printf '%s\n' "${MOLARCHY_PACMAN_DB_LOCK:-${db%/}/db.lck}"
}
opt_pacman_db_detect() { has pacman || no "pacman not found"; }
opt_pacman_db_run() {
  local n=0 lock was
  has pacdiff && n=$(pacdiff -o 2>/dev/null | grep -c . || true)
  DETAIL="$n .pacnew/.pacsave files"
  ((n > 0)) && DETAIL+=" (review with: pacdiff)"
  lock=$(pacman_db_lock)
  [[ -e $lock ]] || return 0
  was=$DETAIL
  if pgrep -x pacman >/dev/null 2>&1; then
    DETAIL="$was; pacman is running"
  elif dry_run; then
    DETAIL="$was; stale db.lck, would offer to remove it"
  elif opt_offer "Pacman's database lock is stale (no pacman is running). Remove it?"; then
    opt_root pacman-lock || return
    DETAIL="$was; removed stale db.lck"
  else
    DETAIL="$was; stale db.lck left in place"
  fi
}

# Tasks whose run step reads and reports before it changes anything, so a
# preview can still run them (they honour dry_run for the part that changes).
opt_reports() {
  [[ $1 == btrfs-scrub || $1 == btrfs-alloc || $1 == failed-units || $1 == docker || $1 == pacman-db ]]
}

cmd_optimize() {
  local only='' task id root label desc
  while (($#)); do
    case $1 in
      --only)
        only=${2:?--only needs ids}
        shift
        ;;
      --only=*) only=${1#*=} ;;
      --list)
        for task in "${OPT_TASKS[@]}"; do
          IFS='|' read -r id root label desc <<<"$task"
          printf '%-14s %s%s\n' "$id" "$desc" "$( ((root)) && echo " (root)")"
        done
        return 0
        ;;
      -h | --help)
        optimize_usage
        return 0
        ;;
      *) die "$EXIT_USAGE" "optimize: unknown option '$1'" ;;
    esac
    shift
  done

  for id in ${only//,/ }; do
    printf '%s\n' "${OPT_TASKS[@]}" | grep -q "^$id|" ||
      die "$EXIT_USAGE" "unknown task '$id' (see: molarchy optimize --list)"
  done

  whitelist_load
  acquire_lock

  # Without a terminal and without --yes this is a preview, like every other command.
  if ! dry_run && ! interactive && [[ ${ASSUME_YES:-0} != 1 ]]; then
    export DRY_RUN=1
    [[ -t 0 && -t 1 ]] || warn "not a terminal: nothing was changed (pass --yes to run the tasks)"
  fi

  # Which tasks apply here, and why the others don't.
  local fn
  local -A skip=()
  for task in "${OPT_TASKS[@]}"; do
    IFS='|' read -r id root label desc <<<"$task"
    [[ -z $only || ,$only, == *,$id,* ]] || continue
    fn=opt_${id//-/_}
    REASON=''
    "${fn}_detect" || skip[$id]=${REASON:-not applicable}
  done

  # On a terminal, tick what to run. Each line says what the task does.
  local chosen=''
  if interactive && ! dry_run; then
    local -a lines=()
    for task in "${OPT_TASKS[@]}"; do
      IFS='|' read -r id root label desc <<<"$task"
      [[ -z $only || ,$only, == *,$id,* ]] || continue
      [[ -n ${skip[$id]+x} ]] && continue
      ((root)) && desc+=" (root)"
      lines+=("$(printf '%-20s' "$label") $desc")
    done
    if ((${#lines[@]})); then
      say ""
      chosen=$(pick_many "Run which maintenance tasks?" '*' "${lines[@]}") || exit "$EXIT_CANCELLED"
      [[ -n $chosen ]] || {
        say "Nothing selected."
        return 0
      }
    fi
  fi

  say ""
  local rc result records='' failed=0
  for task in "${OPT_TASKS[@]}"; do
    IFS='|' read -r id root label desc <<<"$task"
    [[ -z $only || ,$only, == *,$id,* ]] || continue
    fn=opt_${id//-/_}
    REASON='' DETAIL=''
    if [[ -n ${skip[$id]+x} ]]; then
      result=skipped REASON=${skip[$id]}
    elif [[ -n $chosen ]] && ! grep -q "^$(printf '%-20s' "$label") " <<<"$chosen"; then
      continue
    elif dry_run && ! opt_reports "$id"; then
      result=would-run
    else
      rc=0
      "${fn}_run" || rc=$?
      case $rc in
        0) result="done" ;;
        2) result=skipped ;;
        *)
          result=failed REASON=${REASON:-failed}
          failed=$((failed + 1))
          ;;
      esac
    fi

    case $result in
      done) say "  ${C_GREEN}✓${C_RESET} $(printf '%-20s' "$label") ${C_DIM}${DETAIL:-done}${C_RESET}" ;;
      would-run) say "  ${C_BLUE}·${C_RESET} $(printf '%-20s' "$label") ${C_DIM}would run${C_RESET}" ;;
      skipped) say "  ${C_DIM}- $(printf '%-20s' "$label") skipped ($REASON)${C_RESET}" ;;
      failed) say "  ${C_RED}✗${C_RESET} $(printf '%-20s' "$label") failed ($REASON)" ;;
    esac
    records+=$(jq -nc --arg id "$id" --arg label "$label" --argjson root "$root" --arg result "$result" \
      --arg detail "$DETAIL" --arg reason "$REASON" --arg desc "$desc" \
      '{id: $id, label: $label, description: $desc, needsRoot: ($root == 1), result: $result,
        detail: (if $detail == "" then null else $detail end),
        reason: (if $reason == "" or $result == "done" then null else $reason end)}')$'\n'
  done

  [[ ${MOLARCHY_JSON:-0} == 1 ]] && jq -sc '{schema: 1, mode: "optimize", tasks: .}' <<<"$records"
  ((failed == 0)) || return "$EXIT_PARTIAL"
}
