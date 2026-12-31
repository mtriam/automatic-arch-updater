# bash completion for aau

# names to complete; nothing here asks for sudo or changes anything
_aau_names() {
  case $1 in
    foreign) pacman -Qmq ;;
    vcs)     pacman -Qmq | grep -E -- '-(git|svn|hg|bzr)$' ;;
    local)   aau --local-list | awk '$1 !~ /^#/ && NF > 1 { print $1 }' ;;
    held)    aau --held | awk 'NF == 2 { print $1 }'; echo all ;;
    keys)    awk -F'\t' '!/^#/ && NF > 1 { print $NF }' "${AAU_CONF:-/etc/aau/aau.conf}" ;;
  esac 2>/dev/null
}

# "aur status" for both "aau aur status" and "aau --ab-status"
_aau_of_option() {
  case $1 in
    --ab-status) echo "aur status" ;; --accept-aur) echo "aur accept" ;; --accept-build) echo "aur install-kept" ;; --ab-retry) echo "aur retry" ;;
    --aurck) echo "aur check" ;; --aur-rebuild) echo "aur rebuild" ;;
    --local-add) echo "local add" ;; --local-update) echo "local update" ;; --local-remove) echo "local remove" ;;
    --log) echo "log show" ;; --history) echo "log history" ;; --warnings) echo "log warnings" ;;
    --get) echo "config get" ;; --set) echo "config set" ;; --install) echo "service install" ;;
    --news) echo news ;; --plan) echo plan ;; --rollback) echo rollback ;; --unhold) echo unhold ;;
  esac
}

_aau() {
  local cur=${COMP_WORDS[COMP_CWORD]} group=${COMP_WORDS[1]-} verb=${COMP_WORDS[2]-} key="" first=3 words="" n
  COMPREPLY=()
  if ((COMP_CWORD == 1)); then
    if [[ $cur == -* ]]; then
      words="--ab-retry --ab-status --accept-aur --accept-build --aur-commits --aur-rebuild --aurck --check --config --defaults
             --diff --doctor --get --held --help --history --install --list --local-add --local-list --local-remove
             --local-status --local-update --log --news --notifications --notify-test --plan --refused --remove
             --restart-services --rollback --set --status --undescribed --unhold --version --warnings"
    else
      words="aur local config log notify service restart plan rollback held unhold doctor version help news"
    fi
  else
    case $group in
      -*) key=$(_aau_of_option "$group"); first=2 ;;
      news|plan|rollback|unhold) key=$group; first=2 ;;
      aur|local|config|log|notify|service)
        if [[ $group == log && $verb == [-0-9]* ]] && ((COMP_CWORD > 2)); then
          key="log show"; first=2
        elif ((COMP_CWORD == 2)); then
          case $group in
            aur)     words="status accept install-kept retry refused check commits rebuild" ;;
            local)   words="list status add update remove" ;;
            config)  words="list get set diff defaults check undescribed" ;;
            log)     words="show history warnings"; [[ $cur != -* ]] || words="-s -m -k -f" ;;
            notify)  words="list test" ;;
            service) words="install remove" ;;
          esac
        else
          key="$group $verb"
        fi ;;
    esac
    n=$((COMP_CWORD - first))
    case $key in
      "aur status"|"aur accept"|"aur install-kept"|"aur retry") words=$(_aau_names foreign) ;;
      "aur check") if [[ $cur == -* ]]; then words="-v --vaur"; else words=$(_aau_names foreign); fi ;;
      "aur rebuild") ((n > 0)) || words=$(_aau_names vcs) ;;
      "local update"|"local remove") ((n > 0)) || words=$(_aau_names local) ;;
      "local add")
        if ((n == 0)); then words=$(_aau_names foreign)
        elif ((n == 1)); then compopt -o filenames 2>/dev/null; mapfile -t COMPREPLY < <(compgen -d -- "$cur"); return; fi ;;
      "config get") ((n > 0)) || words=$(_aau_names keys) ;;
      "config set")
        # bash splits KEY=VALUE at "=": what follows it is the value, not another key
        if [[ $cur != "=" && ( -z $cur || ${COMP_WORDS[COMP_CWORD - 1]} != "=" ) ]]; then
          words=$(_aau_names keys | sed 's/$/=/'); compopt -o nospace 2>/dev/null
        fi ;;
      "log show") words="-s -m -k -f" ;;
      "log history") words="-q" ;;
      "log warnings") words="-a --no-mark" ;;
      "service install") ((n > 0)) || words="30m 1h 2h 6h 1d" ;;
      news) ((n > 0)) || words="new" ;;
      plan) words="--manual" ;;
      rollback) words="-n" ;;
      unhold) words=$(_aau_names held) ;;
    esac
  fi
  mapfile -t COMPREPLY < <(compgen -W "$words" -- "$cur")
}
complete -F _aau aau
