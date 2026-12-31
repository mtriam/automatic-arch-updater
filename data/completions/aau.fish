# fish completion for aau

# names to complete; nothing here asks for sudo or changes anything
function __aau_names
    switch $argv[1]
        case foreign
            pacman -Qmq 2>/dev/null
        case vcs
            pacman -Qmq 2>/dev/null | string match -r -- '.*-(?:git|svn|hg|bzr)$'
        case local
            aau --local-list 2>/dev/null | awk '$1 !~ /^#/ && NF > 1 { print $1 }'
        case held
            aau --held 2>/dev/null | awk 'NF == 2 { print $1 }'
            echo all
        case keys
            set -l conf /etc/aau/aau.conf
            set -q AAU_CONF; and set conf $AAU_CONF
            awk -F'\t' '!/^#/ && NF > 1 { print $NF }' $conf 2>/dev/null
    end
end

# prints the command being typed ("aur status", also for --ab-status) and the number of the argument (0 = first)
function __aau_key
    set -l t (commandline -opc)
    set -e t[1]
    set -q t[1]; or return
    set -l key
    set -l used 1
    switch $t[1]
        case --ab-status
            set key aur status
        case --accept-aur
            set key aur accept
        case --accept-build
            set key aur install-kept
        case --ab-retry
            set key aur retry
        case --aurck
            set key aur check
        case --aur-rebuild
            set key aur rebuild
        case --local-add
            set key local add
        case --local-update
            set key local update
        case --local-remove
            set key local remove
        case --log
            set key log show
        case --history
            set key log history
        case --warnings
            set key log warnings
        case --get
            set key config get
        case --set
            set key config set
        case --install
            set key service install
        case --plan --rollback --unhold
            set key (string sub -s 3 -- $t[1])
        case plan rollback unhold
            set key $t[1]
        case aur local config log notify service
            if test $t[1] = log; and string match -qr '^[-0-9]' -- "$t[2]"
                set key log show
            else if set -q t[2]
                set key $t[1] $t[2]
                set used 2
            else
                set key $t[1]
                set used 1
            end
    end
    echo "$key"
    math (count $t) - $used
end

function __aau_at # KEY... : one of these commands is being typed
    set -l k (__aau_key)
    contains -- "$k[1]" $argv
end

function __aau_first # KEY... : and its first argument
    set -l k (__aau_key)
    contains -- "$k[1]" $argv; and test "$k[2]" = 0
end

function __aau_second # KEY... : and its second argument
    set -l k (__aau_key)
    contains -- "$k[1]" $argv; and test "$k[2]" = 1
end

complete -c aau -f

set -l top '__fish_is_first_arg'
complete -c aau -n $top -a aur -d 'AUR packages and the automatic build'
complete -c aau -n $top -a local -d 'packages from your own PKGBUILD'
complete -c aau -n $top -a config -d settings
complete -c aau -n $top -a log -d 'run logs, history, warnings'
complete -c aau -n $top -a notify -d notifications
complete -c aau -n $top -a service -d 'the background service'
complete -c aau -n $top -a restart -d 'restart services running old code'
complete -c aau -n $top -a plan -d 'what a run would do'
complete -c aau -n $top -a rollback -d 'undo a transaction'
complete -c aau -n $top -a held -d 'versions held after a rollback'
complete -c aau -n $top -a unhold -d 'release held versions'
complete -c aau -n $top -a doctor -d 'check the installation'
complete -c aau -n $top -a version -d 'installed versions'
complete -c aau -n $top -a news -d 'unread Arch news'
complete -c aau -n $top -a help -d 'all commands'
for o in ab-retry ab-status accept-aur accept-build aur-commits aur-rebuild aurck check config defaults diff doctor get held help \
        history install list local-add local-list local-remove local-status local-update log news notifications \
        notify-test plan refused remove restart-services rollback set status undescribed unhold version warnings
    complete -c aau -n $top -l $o
end

complete -c aau -n '__aau_at news' -a new -d 'only the unread news, in full'

for pair in 'status:auto-build state' 'accept:review and accept recipes' 'install-kept:decide about a kept build' 'retry:try a failed build again' \
        'refused:refused builds' 'check:AUR check by hand' 'commits:new commits of -git packages' 'rebuild:rebuild a -git package'
    set -l p (string split : -- $pair)
    complete -c aau -n '__aau_at aur' -a $p[1] -d $p[2]
end
for pair in 'list:packages with a directory' 'status:what needs a rebuild' 'add:build from a directory' \
        'update:pull and build' 'remove:forget the directory'
    set -l p (string split : -- $pair)
    complete -c aau -n '__aau_at local' -a $p[1] -d $p[2]
end
for pair in 'list:every setting' 'get:print one value' 'set:change values' 'diff:differences from recommended' \
        'defaults:write the recommended values' 'check:self-test of the rule order' 'undescribed:questions without a description'
    set -l p (string split : -- $pair)
    complete -c aau -n '__aau_at config' -a $p[1] -d $p[2]
end
complete -c aau -n '__aau_at log' -a show -d 'open a run log'
complete -c aau -n '__aau_at log' -a history -d 'one line per run'
complete -c aau -n '__aau_at log' -a warnings -d 'last warnings and errors'
complete -c aau -n '__aau_at notify' -a list -d 'last notifications'
complete -c aau -n '__aau_at notify' -a test -d 'send a test notification'
complete -c aau -n '__aau_at service' -a install -d 'install and start'
complete -c aau -n '__aau_at service' -a remove -d 'stop and remove'

complete -c aau -n '__aau_at "aur status" "aur accept" "aur install-kept" "aur retry" "aur check"' -a '(__aau_names foreign)'
complete -c aau -n '__aau_first "local add"' -a '(__aau_names foreign)'
complete -c aau -n '__aau_second "local add"' -a '(__fish_complete_directories)'
complete -c aau -n '__aau_first "aur rebuild"' -a '(__aau_names vcs)'
complete -c aau -n '__aau_first "local update" "local remove"' -a '(__aau_names local)'
complete -c aau -n '__aau_first "config get"' -a '(__aau_names keys)'
complete -c aau -n '__aau_at "config set"' -a '(__aau_names keys | string replace -r \'$\' =)'
complete -c aau -n '__aau_at unhold' -a '(__aau_names held)'
complete -c aau -n '__aau_first "service install"' -a '30m 1h 2h 6h 1d'
complete -c aau -n '__aau_at "aur check"' -s v
complete -c aau -n '__aau_at "aur check"' -l vaur
complete -c aau -n '__aau_at "log show" log' -s s -d service
complete -c aau -n '__aau_at "log show" log' -s m -d manual
complete -c aau -n '__aau_at "log show" log' -s k -d 'kept logs'
complete -c aau -n '__aau_at "log show" log' -s f -d follow
complete -c aau -n '__aau_at "log history"' -s q
complete -c aau -n '__aau_at "log warnings"' -s a
complete -c aau -n '__aau_at "log warnings"' -l no-mark
complete -c aau -n '__aau_at plan' -l manual
complete -c aau -n '__aau_at rollback' -s n
