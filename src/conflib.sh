# shared by aau and aau-config (not by aau-root)


wrap() { # width text...
  local w=$1; shift
  fold -s -w "$w" <<<"$*"
}

# the text of the config file (stdout)
config_text() {
    echo "# aau configuration - written by 'aau --config' ($(date '+%F %T'))"
    echo "# aau-config-version: $CONFIG_VERSION"
    echo "#"
    echo "# One line per question:   <action><TAB><key>      (lines starting with # are ignored)"
    echo "# Actions: yes  = answer yes automatically"
    echo "#          no   = answer no automatically"
    echo "#          ask  = you answer (type + Enter, then aau continues)"
    echo "#          (pacnew: you keep the keyboard for pacdiff; Ctrl-] = back)"
    echo "#          skip = press Enter for you (list questions only)"
    echo "#          stop = (service lines only) the service stops and notifies you; the same as ask there"
    echo "# One config for both: the service STOPS and notifies you at every ask / hold,"
    echo "# then you run 'aau' and answer those questions yourself."
    echo "# Some questions have a second line  <action><TAB><key>@service  = what the background service answers"
    echo "# (no such line = the service answers like a manual run)."
    echo "# Edit by hand or use the menu: aau --config   (aau --list shows everything)"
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

# CONF_NOW: what the config file holds right now ("none" = no file)
CONF_STAMP=""   # set by the menu and by --set (never taken from the environment)
conf_stamp() {
  if [ -f "$CONF" ]; then CONF_NOW=$(sha256sum < "$CONF"); else CONF_NOW=none; fi
}

# 1 = could not save, 3 = CONF_STAMP is set (menu, --set) and the file is not the one that was read
save_config() {
  # no temp file that your user can write: the text goes through a pipe straight into a root-owned file
  as_root install -d -m 755 -o root -g root -- "${CONF%/*}" || return 1
  local new=$CONF.new.$$   # a name of its own: two saves at once must not write into one file
  if ( set -o pipefail; config_text | as_root tee -- "$new" >/dev/null ); then
    # checked after the sudo password was typed, so a save made while the prompt waited is seen
    if [ -n "$CONF_STAMP" ]; then
      conf_stamp
      [ "$CONF_NOW" = "$CONF_STAMP" ] || { as_root rm -f -- "$new"; return 3; }
    fi
    # the previous file (hand-written comments, keys this version does not know) stays next to the new one
    if { [ ! -f "$CONF" ] || [ -L "$CONF" ] || as_root cp -p -- "$CONF" "$CONF.bak"; } \
       && as_root chown root:root -- "$new" \
       && as_root chmod 644 -- "$new" \
       && as_root mv -f -- "$new" "$CONF"; then
      return 0
    fi
  fi
  as_root rm -f -- "$new" 2>/dev/null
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

# is [chaotic-aur] configured in pacman.conf? (cached; tests set HAS_CHAOTIC or AAU_PACMAN_CONF)
has_chaotic() {
  if [ -z "${HAS_CHAOTIC:-}" ]; then
    if grep -qs "^\[${ATOLL_CHAOTIC_REPO:-chaotic-aur}\]" "${AAU_PACMAN_CONF:-/etc/pacman.conf}"; then HAS_CHAOTIC=1; else HAS_CHAOTIC=0; fi
  fi
  [ "$HAS_CHAOTIC" = 1 ]
}

# Are there packages from chaotic-aur / the AUR installed here (what the package check would look at)?
# Cached; tests set HAS_CHAOTIC_PKGS / HAS_AUR_PKGS (1 or 0). Called directly (not in $(...)), so the cache survives.
has_chaotic_pkgs() {
  if [ -z "${HAS_CHAOTIC_PKGS:-}" ]; then
    if has_chaotic && [ -n "$(comm -12 <(pacman -Qq 2>/dev/null | sort) <(pacman -Slq "${ATOLL_CHAOTIC_REPO:-chaotic-aur}" 2>/dev/null | sort) | head -n 1)" ]; then
      HAS_CHAOTIC_PKGS=1
    else
      HAS_CHAOTIC_PKGS=0
    fi
  fi
  [ "$HAS_CHAOTIC_PKGS" = 1 ]
}

has_aur_pkgs() {
  if [ -z "${HAS_AUR_PKGS:-}" ]; then
    if declare -F load_foreign_package_names >/dev/null; then   # aau-config: ask pacman once, keep the list
      load_foreign_package_names
      if [ "$FOREIGN_PACKAGE_QUERY" = ok ] && [ "${#FOREIGN_PACKAGE_NAMES[@]}" -gt 0 ]; then HAS_AUR_PKGS=1; else HAS_AUR_PKGS=0; fi
    elif [ -n "$(pacman -Qmq 2>/dev/null | head -n 1)" ]; then HAS_AUR_PKGS=1; else HAS_AUR_PKGS=0; fi
  fi
  [ "$HAS_AUR_PKGS" = 1 ]
}

# set the value of a catalog key and remember it in DETECTED
setk() { # key value
  local i
  i=$(idx_of "$1"); [ "$i" -ge 0 ] || return 0
  V[i]=$2; DETECTED+="${DETECTED:+ }$1"
  return 0
}

# a config that is created without the menu (aau --install, aau-config --defaults) gets the recommended service
# values too: without a line "<key>@service" the service answers like a manual run, i.e. it would stop on orphans
fill_service_defaults() {
  local j
  for ((j = 0; j < ${#K[@]}; j++)); do
    is_split "$j" || continue
    [ -n "${VS[j]}" ] || VS[j]=$(svc_default "${K[j]}" "${V[j]}")
  done
  return 0
}

# first config only: switch on what this machine uses (paru, chaotic-aur, aur-scan, the tools of the Atoll check).
# Sets DETECTED (the keys that were switched on).
detect_defaults() {
  local aur=0 cha=0
  DETECTED=""
  command -v paru >/dev/null 2>&1 && aur=1
  has_chaotic && cha=1
  [ "$aur" = 0 ] || setk aur.master yes
  [ "$cha" = 0 ] || setk ck.chaotic yes
  if [ "$aur" = 1 ] || [ "$cha" = 1 ]; then
    if command -v aur-scan >/dev/null 2>&1; then setk ck.scan yes; fi
    if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then setk ck.atoll yes; fi
  fi
  return 0
}
