# shared by upd and upd-config (not by upd-root)


wrap() { # width text...
  local w=$1; shift
  fold -s -w "$w" <<<"$*"
}

# the text of the config file (stdout)
config_text() {
    echo "# upd configuration - written by 'upd --config' ($(date '+%F %T'))"
    echo "# upd-config-version: $CONFIG_VERSION"
    echo "#"
    echo "# One line per question:   <action><TAB><key>      (lines starting with # are ignored)"
    echo "# Actions: yes  = answer yes automatically"
    echo "#          no   = answer no automatically"
    echo "#          ask  = you answer (type + Enter, then upd continues)"
    echo "#          (pacnew: yes = answers yes, then you keep the keyboard; Ctrl-] = back. AUR review: yes = you answer and read the diff)"
    echo "#          skip = press Enter for you (list questions only)"
    echo "#          stop = (service lines only) the service stops and notifies you; the same as ask there"
    echo "# One config for both: the service STOPS and notifies you at every ask / hold,"
    echo "# then you run 'upd' and answer those questions yourself."
    echo "# Some questions have a second line  <action><TAB><key>@service  = what the background service answers"
    echo "# (no such line = the service answers like a manual run)."
    echo "# Edit by hand or use the menu: upd --config   (upd --list shows everything)"
    local i first
    for ((i = 0; i < ${#K[@]}; i++)); do
      [ "${K[i]}" = svc.enable ] && continue   # real state lives in systemd, not in this file
      first=${IDS[i]%%;;*}
      echo
      echo "# ${TI[i]}"
      if [ -n "${DE[i]}" ]; then
        wrap 90 "${DE[i]}" | sed 's/ *$//; s/^/#   /'
      else
        echo "#   No description yet (question from the ${DOM[i]} translation file, rarely seen)."
      fi
      echo "#   Question: \"$first\""
      echo "#   Recommended: ${D[i]}    Allowed: $(opts_of "$i")"
      if is_split "$i"; then echo "#   Service (line <key>@service) allowed: $(sopts_of "$i")"; fi
      printf '%s\t%s\n' "${V[i]}" "${K[i]}"
      if is_split "$i" && [ -n "${VS[i]}" ]; then printf '%s\t%s@service\n' "${VS[i]}" "${K[i]}"; fi
    done
}

save_config() {
  # no temp file that your user can write: the text goes through a pipe straight into a root-owned file
  as_root install -d -m 755 -o root -g root -- "${CONF%/*}" || return 1
  if ( set -o pipefail; config_text | as_root tee -- "$CONF.new" >/dev/null ) \
     && as_root chown root:root -- "$CONF.new" \
     && as_root chmod 644 -- "$CONF.new" \
     && as_root mv -f -- "$CONF.new" "$CONF"; then
    return 0
  fi
  as_root rm -f -- "$CONF.new" 2>/dev/null
  return 1
}

# ------------------------------------------------------------------- colors
setup_colors() {
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    R=$'\e[0m'; B=$'\e[1m'; DIM=$'\e[2m'; REV=$'\e[7m'
    GRN=$'\e[32m'; RED=$'\e[31m'; YEL=$'\e[33m'; CYN=$'\e[36m'; BLU=$'\e[34m'
  else
    R=''; B=''; DIM=''; REV=''; GRN=''; RED=''; YEL=''; CYN=''; BLU=''
  fi
}
