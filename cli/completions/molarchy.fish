# fish completion for molarchy

set -l commands check clean scan purge installer uninstall optimize analyze status history completion update remove version

function __molarchy_categories
    molarchy clean --list 2>/dev/null | string replace -r '^(\S+)\s+(.*)$' '$1\t$2'
end

function __molarchy_tasks
    molarchy optimize --list 2>/dev/null | string replace -r '^(\S+)\s+(.*)$' '$1\t$2'
end

function __molarchy_apps
    molarchy uninstall --list --json 2>/dev/null | jq -r '.[] | "\(.id)\t\(.source)"' 2>/dev/null
end

complete -c molarchy -f
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a check -d 'Dry-run everything, then pick what to run'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a clean -d 'Scan categories, then pick what to clean'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a scan -d 'Scan only and refresh the cached result'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a purge -d 'Remove build artifacts from idle projects'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a installer -d 'Remove leftover installers from Downloads'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a uninstall -d 'Remove an app and what it leaves behind'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a optimize -d 'Run maintenance tasks'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a analyze -d 'Explore disk usage'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a status -d 'System dashboard with a health score'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a history -d 'Show what molarchy has deleted'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a completion -d 'Print a shell completion script'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a update -d 'Update molarchy'
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a remove -d "Delete molarchy's own config, cache and log"
complete -c molarchy -n "not __fish_seen_subcommand_from $commands" -a version -d 'Print the version'

complete -c molarchy -s n -l dry-run -d 'Change nothing; show what would happen'
complete -c molarchy -s y -l yes -d 'No prompts'
complete -c molarchy -l json -d 'Machine-readable output'
complete -c molarchy -l debug -d 'Trace to stderr'
complete -c molarchy -s q -l quiet -d 'Errors only'
complete -c molarchy -l no-color -d 'Plain output'
complete -c molarchy -s h -l help -d 'Show help'

complete -c molarchy -n '__fish_seen_subcommand_from clean' -l only -x -a '(__fish_append , (__molarchy_categories))' -d 'Only these categories'
complete -c molarchy -n '__fish_seen_subcommand_from clean' -l except -x -a '(__fish_append , (__molarchy_categories))' -d 'Skip these categories'
complete -c molarchy -n '__fish_seen_subcommand_from clean scan' -l verbose -d 'Also show empty and unavailable categories'
complete -c molarchy -n '__fish_seen_subcommand_from clean' -l list -d 'List category ids'
complete -c molarchy -n '__fish_seen_subcommand_from clean' -l whitelist -x -a 'edit list add rm' -d 'Manage protected paths'

complete -c molarchy -n '__fish_seen_subcommand_from purge' -l days -x -d 'Idle days before a project is ticked'
complete -c molarchy -n '__fish_seen_subcommand_from purge' -l all -d 'Include active projects'
complete -c molarchy -n '__fish_seen_subcommand_from purge' -l paths -d 'Edit the folders to scan'
complete -c molarchy -n '__fish_seen_subcommand_from purge analyze' -a '(__fish_complete_directories)'

complete -c molarchy -n '__fish_seen_subcommand_from uninstall' -a '(__molarchy_apps)'
complete -c molarchy -n '__fish_seen_subcommand_from uninstall' -l with-data -d 'Also remove config and data'
complete -c molarchy -n '__fish_seen_subcommand_from uninstall' -l permanent -d 'Delete leftovers instead of trashing them'
complete -c molarchy -n '__fish_seen_subcommand_from uninstall' -l list -d 'List apps that can be uninstalled'

complete -c molarchy -n '__fish_seen_subcommand_from optimize' -l only -x -a '(__fish_append , (__molarchy_tasks))' -d 'Only these tasks'
complete -c molarchy -n '__fish_seen_subcommand_from optimize' -l list -d 'List task ids'

complete -c molarchy -n '__fish_seen_subcommand_from analyze' -l depth -x -d 'Levels of children in --json'
complete -c molarchy -n '__fish_seen_subcommand_from analyze' -l all-mounts -d 'Cross into other filesystems'

complete -c molarchy -n '__fish_seen_subcommand_from status' -l watch -d 'Stream NDJSON'
complete -c molarchy -n '__fish_seen_subcommand_from status' -l interval -x -d 'Refresh interval, e.g. 2s'

complete -c molarchy -n '__fish_seen_subcommand_from history' -l since -x -a '24h 7d 30d' -d 'Only newer entries'
complete -c molarchy -n '__fish_seen_subcommand_from history' -l cmd -x -a 'clean purge installer uninstall optimize analyze' -d 'Only this command'

complete -c molarchy -n '__fish_seen_subcommand_from completion' -a 'fish bash zsh'
