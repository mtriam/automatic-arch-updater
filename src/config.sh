# src/config.sh
# the menu of aau-config: four tabs (General, Service, Manual, Advanced)

ky() { printf '\e[22m%s%s%s\e[39m' "$YEL$B" "$1" "$R"; }
ky_v() { printf -v "$1" '\e[22m%s%s%s\e[39m' "$YEL$B" "$2" "$R"; }

# $PLAIN: the string without color codes
plain() {
  PLAIN=$1
  while [[ $PLAIN =~ $'\e'\[[0-9\;]*m ]]; do PLAIN=${PLAIN//"${BASH_REMATCH[0]}"/}; done
}

# $CLEN: characters in a UTF-8 string, in every locale (continuation bytes are not counted)
clen() {
  local LC_ALL=C
  local t=${1//[$'\x80'-$'\xbf']/}
  CLEN=${#t}
}

# key_hit X Y: the hint (key or description, lines 2-4 as drawn: KDRAW) there -> HITKEY, HITN (its number
# in the line). On the description of two keys it is the second (forward) one, for ". ," the first.
key_hit() {
  local x=$1 y=$2 rest keys d col=1 at tok hit="" toks kw n=0
  [[ $x =~ ^[0-9]+$ && $y =~ ^[234]$ ]] || return 1
  rest=${KDRAW[y - 2]-}
  while [[ $rest == *$'\e[22m'* ]]; do
    plain "${rest%%$'\e[22m'*}"; clen "$PLAIN"; col=$((col + CLEN))
    rest=${rest#*$'\e[22m'}
    plain "${rest%%$'\e[39m'*}"; keys=$PLAIN
    rest=${rest#*$'\e[39m'}
    plain "${rest%%$'\e[22m'*}"; d=${PLAIN%%  *}
    clen "$keys"; kw=$CLEN; clen "$d"
    if [ "$x" -ge "$col" ] && [ "$x" -lt $((col + kw + CLEN)) ]; then
      read -ra toks <<<"$keys"
      at=$col
      for tok in "${toks[@]}"; do
        clen "$tok"
        [ "$x" -ge "$at" ] && [ "$x" -lt $((at + CLEN)) ] && hit=$tok
        at=$((at + CLEN + 1))
      done
      if [ -z "$hit" ]; then
        hit=${toks[${#toks[@]} - 1]}
        [ "$keys" != ". ," ] || hit=.
      fi
      case $hit in
        '↑') HITKEY=$'\e[A' ;; '↓') HITKEY=$'\e[B' ;; '→') HITKEY=$'\e[C' ;; '←') HITKEY=$'\e[D' ;;
        Enter) HITKEY="" ;; Q/Esc) HITKEY=q ;; *) HITKEY=$hit ;;
      esac
      HITN=$n
      return 0
    fi
    col=$((col + kw)); n=$((n + 1))
  done
  return 1
}

# a left press on a key hint turns $KEY into that key
key_click() { # key
  [[ $1 == $'\e[<0;'*M ]] || return 0
  local s=${1#*<} b x y
  IFS=';' read -r b x y <<<"${s%M}"
  if info_hit "$x" "$y"; then KEY=i
  elif key_hit "$x" "$y"; then KEY=$HITKEY; fi
  return 0
}

# clickable hints of the open box: FSPAN ("line first last id"), filled while the box is drawn
# fseg ID STYLE TEXT [STYLE2 TEXT2]: appends the text to FTXT (line FROW, column FCOL); with an ID it is one
# clickable span, also when its two parts have different styles
fseg() {
  local st=$2 st2=${4-} w
  clen "$3${5-}"; w=$CLEN
  if [ -n "$1" ]; then
    FSPAN+=("$FROW $FCOL $((FCOL + w - 1)) $1")
    [ "${HOVER-}" != "f:$FROW:$1" ] || { st=$REV$B; st2=$REV$B; }
  fi
  FTXT+=$st$3$R; [ -z "${5-}" ] || FTXT+=$st2$5$R
  FCOL=$((FCOL + w))
}
# foot_hit X Y -> HITKEY (the key of the hint there), FHIT ("line:id")
foot_hit() {
  local e l a z id
  for e in ${FSPAN[@]+"${FSPAN[@]}"}; do
    read -r l a z id <<<"$e"
    [ "$2" = "$l" ] && [ "$1" -ge "$a" ] && [ "$1" -le "$z" ] || continue
    case $id in
      enter) HITKEY="" ;; esc) HITKEY=$'\e' ;; ctrlu) HITKEY=$'\x15' ;; ctrlw) HITKEY=$'\x17' ;;
      up) HITKEY=$'\e[A' ;; down) HITKEY=$'\e[B' ;; right) HITKEY=$'\e[C' ;; left) HITKEY=$'\e[D' ;;
      pgup) HITKEY=$'\e[5~' ;; pgdn) HITKEY=$'\e[6~' ;; home) HITKEY=$'\e[H' ;; end) HITKEY=$'\e[F' ;;
      space) HITKEY=" " ;; rowall) HITKEY=a ;; add) HITKEY=+ ;;
      i) HITKEY=i ;; dir) HITKEY=s ;; tab) HITKEY=$'\t' ;;
    esac
    FHIT=$l:$id
    return 0
  done
  return 1
}
# a left press on a hint of the box turns $KEY into that key
foot_click() { # key
  [[ $1 == $'\e[<0;'*M ]] || return 0
  local s=${1#*<} b x y
  IFS=';' read -r b x y <<<"${s%M}"
  if foot_hit "$x" "$y"; then KEY=$HITKEY; fi
  return 0
}
# edit_foot LINE WIDTH "keys|description"... -> FTXT: the key line of an editor, WIDTH columns
edit_foot() {
  local iw=$2 pair k d w used=0 id pad
  FTXT=""; FROW=$1; FCOL=5
  shift 2
  for pair; do
    k=${pair%%|*}; d=${pair#*|}
    clen "$k"; w=$((CLEN + 3)); clen "$d"; w=$((w + CLEN))
    [ $((used + w)) -le "$iw" ] || break
    case $k in
      'PgUp PgDn') fseg pgup "$YEL$B" PgUp; fseg "" "" " "; fseg pgdn "$YEL$B" PgDn; fseg pgdn "$DIM" " $d" ;;
      '←→ Home End')
        fseg left "$YEL$B" '←'; fseg right "$YEL$B" '→'; fseg "" "" " "; fseg home "$YEL$B" Home
        fseg "" "" " "; fseg end "$YEL$B" End; fseg "" "$DIM" " $d" ;;
      *)
        case $k in Enter) id=enter ;; Esc) id=esc ;; Ctrl-U) id=ctrlu ;; Ctrl-W) id=ctrlw ;; *) id="" ;; esac
        fseg "$id" "$YEL$B" "$k"; fseg "$id" "$DIM" " $d" ;;
    esac
    fseg "" "" "  "; used=$((used + w))
  done
  printf -v pad '%*s' $((iw - used)) ""; FTXT+=$pad
}
# pv_keys LINE COL: the "PgUp/PgDn" at the start of the last preview line -> FTXT
pv_keys() {
  FTXT=""; FROW=$1; FCOL=$2
  fseg pgup "" PgUp; fseg "" "" /; fseg pgdn "" PgDn
}

# info_hit X Y: on "i full text" of the status line (line IROW, columns IFIRST..ILAST)
info_hit() { [ "$2" = "${IROW:-0}" ] && [ "$1" -ge "$IFIRST" ] && [ "$1" -le "$ILAST" ]; }

# the question on leaving, its answers marked for the pointer
ASK_TEXT="Unsaved changes - save?"
ASK_WORDS=("[y]es" "[n]o" "[c]ancel")
ask_msg() {
  local w st sep=" "
  MSG="${YEL}${B}${ASK_TEXT}${R}"
  for w in "${ASK_WORDS[@]}"; do
    st=$YEL$B; [ "${HOVER-}" != "p:${w:1:1}" ] || st=$REV$B
    MSG+="$sep${st}${w}${R}"; sep=" ${YEL}/${R} "
  done
}
# ask_spans COL: the question starts at column COL -> PSPAN ("first last key")
ask_spans() {
  local x w
  clen "$ASK_TEXT"; x=$(($1 + CLEN + 1)); PSPAN=()
  for w in "${ASK_WORDS[@]}"; do
    clen "$w"; PSPAN+=("$x $((x + CLEN - 1)) ${w:1:1}"); x=$((x + CLEN + 3))
  done
}
# ask_hit X Y -> HITKEY: the answer there
ask_hit() {
  local e a z k
  [ "$2" = "${PY:-0}" ] || return 1
  for e in ${PSPAN[@]+"${PSPAN[@]}"}; do
    read -r a z k <<<"$e"
    if [ "$1" -ge "$a" ] && [ "$1" -le "$z" ]; then HITKEY=$k; return 0; fi
  done
  return 1
}
# wait for the answer -> KEY. A click beside the answers does nothing, the right button cancels.
ask_save() {
  local s b x y
  PROMPT=1; HOVER=""
  while :; do
    ask_msg; render
    HOVERABLE=1; read_key || KEY=c; HOVERABLE=0
    case "$KEY" in
      __hover|__resize) ;;
      $'\e[<0;'*M)
        s=${KEY#*<}; IFS=';' read -r b x y <<<"${s%M}"
        if ask_hit "$x" "$y"; then KEY=$HITKEY; break; fi ;;
      $'\e[<2;'*M) KEY=c; break ;;
      $'\e[<'*) ;;
      *) break ;;
    esac
  done
  PROMPT=0; HOVER=""
}

# what is under the pointer -> HOVER ("t:TAB", "k:LINE:N" or empty); 0 when it changed
hover_update() { # x y
  local old=${HOVER-} e a z t
  HOVER=""
  if [ "${INBOX:-0}" = 1 ]; then
    if foot_hit "$1" "$2"; then HOVER=f:$FHIT; fi
  elif [ "${PROMPT:-0}" = 1 ]; then
    if ask_hit "$1" "$2"; then HOVER=p:$HITKEY; fi
  elif info_hit "$1" "$2"; then HOVER=i
  elif [ "$2" = 1 ]; then
    for e in ${TABX[@]+"${TABX[@]}"}; do
      read -r a z t <<<"$e"
      if [ "$1" -ge "$a" ] && [ "$1" -le "$z" ] && [ "$t" != "$TABID" ]; then HOVER=t:$t; fi
    done
  elif key_hit "$1" "$2"; then HOVER=k:$2:$HITN; fi
  [ "$HOVER" != "$old" ]
}

# hl LINE N -> $HL: the key line with its N-th hint in reverse video
hl() {
  local rest=$1 n=$2 i=0 pre="" keys after next d
  HL=$1
  while [[ $rest == *$'\e[22m'* ]]; do
    pre+=${rest%%$'\e[22m'*}; rest=${rest#*$'\e[22m'}
    if [ "$i" = "$n" ]; then
      plain "${rest%%$'\e[39m'*}"; keys=$PLAIN
      after=${rest#*$'\e[39m'}; next=""
      [[ $after != *$'\e[22m'* ]] || { next=$'\e[22m'${after#*$'\e[22m'}; after=${after%%$'\e[22m'*}; }
      plain "$after"; d=${PLAIN%%  *}
      HL=$pre$'\e[22m'$R$REV$B$keys$d$R$'\e[39m'$DIM${PLAIN:${#d}}$R$next
      return 0
    fi
    pre+=$'\e[22m'; i=$((i + 1))
  done
}

# fit STRING MAX [MARK] -> $FIT: STRING cut to MAX visible columns (color codes are free); MARK replaces the "…"
# Works on whole runs of text between the color codes: taking one character at a time (${s:i:1}) is quadratic in a
# UTF-8 locale, and the long notes of the panel made moving between the options slow.
fit() {
  local s=$1 max=$2 p=$1 pre rest seg out="" room
  while [[ $p == *$'\e['* ]]; do
    pre=${p%%$'\e['*}; rest=${p#*$'\e['}; rest=${rest#*m}; p=$pre$rest
  done
  if [ "${#p}" -le "$max" ]; then FIT=$s; return; fi
  room=$((max - 1))
  while [ -n "$s" ]; do
    seg=${s%%$'\e'*}
    if [ "${#seg}" -gt "$room" ]; then out+=${seg:0:room}; break; fi
    out+=$seg; room=$((room - ${#seg})); s=${s:${#seg}}
    [ -n "$s" ] || break
    if [[ $s == *m* ]]; then out+=${s%%m*}m; s=${s#*m}; else out+=$s; s=""; fi
  done
  FIT=$out${3:-…}$R
}

# pill_v VALUE [dim] -> PV (no subshell: the menu draws many of these per frame)
pill_v() {
  local c='' label=$1
  case "$1" in
    yes|go|on|normal|vaur|fallback) c=$GRN ;; no|relaxed|aur) c=$RED ;; ask|stop|warn|alert|only) c=$YEL ;; hold|smart|notify|strict|both) c=$CYN ;; skip|all|off) c=$BLU ;;
  esac
  if [ "${2:-0}" = 1 ]; then c=$DIM; else c=$c$B; fi
  # a 7-letter value (relaxed) or 8-letter one (fallback) keeps the pill 10 columns wide
  if [ "${#label}" -gt 7 ]; then printf -v PV '%s‹%s›%s' "$c" "$label" "$R"
  elif [ "${#label}" -gt 6 ]; then printf -v PV '%s‹ %s›%s' "$c" "$label" "$R"; else printf -v PV '%s‹ %-6s ›%s' "$c" "$label" "$R"; fi
}

# ====================================================================== tabs
TAB_IDS=(general service notifications manual advanced)
declare -A TAB_TITLE=([general]=General [service]=Automatic [notifications]=Alerts [manual]=Manual [advanced]=Rare)
declare -A TAB_HINT=(
  [general]="settings for both kinds of update"
  [service]="updates that run on their own"
  [notifications]="what you are told about"
  [manual]="when you run aau yourself"
  [advanced]="questions you will seldom see"
)
TAB_SECS_general="service mirrors aur check upgrade cache restart display config desktop"
TAB_SECS_service="run autoupd mirrors update questions cleanup autobuild autowhen"
TAB_SECS_notifications="notify"
TAB_SECS_manual="update mirrors questions cleanup aur"
TAB_SECS_advanced="rare"
declare -A SECKEYS=(
  [general.service]="svc.enable"
  [general.check]="ck.chaotic ck.atoll ck.vaur ck.scan ab.pkgs"
  [general.mirrors]="opt.hm"
  [general.aur]="aur.master ab.source"
  [service.mirrors]="hm.partial hm.none hm.api"
  [manual.mirrors]="hm.partial hm.none hm.api"
  [general.display]="opt.squeeze opt.summary"
  [general.config]="opt.mouse opt.onelogs opt.oneconf"
  [general.upgrade]="au.libs"
  [general.cache]="au.keepn"
  [general.restart]="au.keep au.allow"
  [general.desktop]="desk.aau desk.config desk.logs desk.tray desk.traywaiting"
  [service.run]="svc.every svc.bootdelay aur.enable fp.update ai.update"
  [service.update]="au.news au.newsfail pm.install au.services au.reboot"
  [service.questions]="pm.pgp pm.replace pm.remove pm.delete pm.provider"
  [service.cleanup]="au.orphans au.cache au.dl au.pacnew au.flatpak"
  [service.autobuild]="ab.enable ab.pkgs ab.cooldown ab.deps ab.prio ab.timeout"
  [service.autoupd]="up.hours up.metered up.ac up.minbat"
  [service.autowhen]="ab.ac ab.minbat ab.minmem ab.cpuwait ab.cpucore ab.cputotal ab.cpuwin ab.retry"
  [notifications.notify]="nt.enable nt.level nt.hook nt.success nt.updated nt.waiting nt.reboot nt.restart nt.outdated nt.aur nt.warn nt.pacwarn nt.warnmax nt.needs nt.failed nt.refused nt.stale nt.buttons nt.icons nt.repeat nt.remind"
  [manual.update]="au.update au.news pm.install au.services au.reboot fp.update ai.update"
  [manual.questions]="pm.pgp pm.replace pm.remove pm.delete pm.provider"
  [manual.cleanup]="au.orphans au.cache au.dl au.pacnew au.flatpak"
  [manual.aur]="aur.enable pr.noreview"
)

TABID=general
TABLIST=(general manual advanced)
declare -A TCUR=() TTOP=()           # cursor / scroll position remembered per tab
declare -A RWC=() OPTC=() STC=()     # caches: risk warning (by index), option lists, section titles
declare -a SD=()                     # recommended SERVICE value of split items
declare -a RBC=() RCC=()             # risk bar / color per level
RULE=""; RULEW=0; RHDR_OK=0; SKIP=0; ROWS=24; COLS=80; LASTSIZE=""; KL1=""; KL2=""; KL3=""; TB=""
PANEH=13; CPT=0; COMPACT=0; WINCHED=0; NMOD=0; SAVED=0; SEARCH_Q=""; FPOS=0; DETECTED=""; IW=""; MISS=""; KG=""
declare -a FOUND=()                  # matches of the last search: "<tab> <index>"

# ====================================================================== risk
# Every option has a risk level that depends on its VALUE: 0 safe, 1 low, 2 medium, 3 high.
# "ask" is safe (the service stops and waits for you). The overall level is the MAXIMUM over all
# shown options, not an average: one red option must not be diluted by many safe ones.
RISK_LABEL=(safe low medium high)
RISK=0; RCOL=""; RBAR=""; RLAB=""; RT=(0 0 0 0); RTMAX=0
RHDR=""; RVL=""; RREASON=""; RVMAX=0; PLVL=0; PHINT=0   # highest risk among the values / risk of the current one

# ============================================================ manual / service columns
COL=0   # 1 while the Automatic tab is shown, else 0
# what is suggested for the service (only a hint in the menu; the default is "same as manual")
declare -A SSUG=([au.news]=stop [pm.install]=yes [au.pacnew]=notify [au.orphans]=notify [au.services]=skip [au.flatpak]=no [au.reboot]=warn
                 [pm.pgp]=stop [pm.replace]=stop [pm.remove]=stop [pm.delete]=stop [pm.provider]=stop [au.cache]=yes
                 [fp.update]=yes [ai.update]=no [aur.enable]=yes [au.dl]=yes
                 [hm.partial]=warn [hm.none]=stop [hm.api]=warn)

# is the menu on the service column of a split item?
on_service() { [ "${COL:-0}" = 1 ] && is_split "$1"; }

# colv IDX -> CV: the value shown in the current column
colv() {
  if [ "${COL:-0}" = 1 ] && [ -n "${VS[$1]-}" ] && is_split "$1"; then CV=${VS[$1]}; else CV=${V[$1]}; fi
}

# recv IDX -> RV: the recommended value in the current column
recv() {
  if on_service "$1"; then RV=${SD[$1]:-${D[$1]}}; else RV=${D[$1]}; fi
}

# rowpill IDX [dim] -> PV: the label of the row: pill of the value, or the number of matched items
rowpill() {
  local i=$1 a=() l
  if [ "${T[i]}" = text ]; then
    read -ra a <<<"${V[i]}"
    if [ "${#a[@]}" -eq 0 ]; then l=none; else l=${#a[@]}; fi
    case "${K[i]}" in svc.every|svc.bootdelay|ab.cooldown|au.keepn|nt.warnmax|nt.stale|nt.repeat|nt.remind|ab.minmem|ab.cpucore|ab.cputotal|ab.cpuwin|ab.retry|ab.timeout|up.hours|up.minbat|ab.minbat) l=${V[i]} ;; esac
    case "${K[i]}" in
      au.keep|au.allow|ab.pkgs)
        list_match_count "${K[i]}" "${V[i]}"
        l="$LM_COUNT/${#a[@]}" ;;
    esac
    case "${K[i]}" in au.keep|au.allow) printf -v PV '%s[ %-6s ]%s' "$CYN$B" "$l" "$R"; return 0 ;; esac
    printf -v PV '%s‹ %-6s ›%s' "$CYN$B" "$l" "$R"
  else
    colv "$i"; pill_v "$CV" "${2:-0}"
  fi
}

# Keep a single live inventory snapshot while the config menu is open.
declare -A LIST_MATCH_CACHE=()
declare -A LIST_MATCH_NAMES_CACHE=()
declare -a ACTIVE_SERVICE_NAMES=() FOREIGN_PACKAGE_NAMES=()
ACTIVE_SERVICE_QUERY=unknown; FOREIGN_PACKAGE_QUERY=unknown

list_match_cache_reset() {
  LIST_MATCH_CACHE=()
  LIST_MATCH_NAMES_CACHE=()
  ACTIVE_SERVICE_NAMES=(); FOREIGN_PACKAGE_NAMES=()
  ACTIVE_SERVICE_QUERY=unknown; FOREIGN_PACKAGE_QUERY=unknown
}

load_active_service_names() {
  local out unit _
  [ "$ACTIVE_SERVICE_QUERY" = unknown ] || return 0
  ACTIVE_SERVICE_QUERY=failed
  command -v systemctl >/dev/null 2>&1 || return 0
  out=$(systemctl list-units --type=service --state=active --no-legend --plain 2>/dev/null) || return 0
  ACTIVE_SERVICE_NAMES=()
  while read -r unit _; do
    [[ $unit == *.service ]] && ACTIVE_SERVICE_NAMES+=("$unit")
  done <<<"$out"
  ACTIVE_SERVICE_QUERY=ok
}

FOREIGN_FD=""; FOREIGN_CACHING=""; FOREIGN_DB=""; FOREIGN_STAMP=""; FOREIGN_CACHE=""; FOREIGN_CACHE_STAMP=""

# -> FOREIGN_STAMP: changes when packages are installed or removed, repositories synced or pacman.conf edited;
# empty when that cannot be told (then nothing is reused)
foreign_stamp() {
  FOREIGN_STAMP=""
  if [ -z "$FOREIGN_DB" ]; then
    FOREIGN_DB=$(pacman-conf DBPath 2>/dev/null) || FOREIGN_DB=""
    FOREIGN_DB=${FOREIGN_DB:-/var/lib/pacman}; FOREIGN_DB=${FOREIGN_DB%/}
  fi
  [ -d "$FOREIGN_DB/local" ] || return 0
  FOREIGN_STAMP=$(stat -c %y -- "$FOREIGN_DB/local" "$FOREIGN_DB/sync" /etc/pacman.conf 2>/dev/null) || true
}

# ask pacman while the menu is still loading; the last line is its exit status.
# Only the interactive menu calls this, and only then is the list reused (tests replace pacman between calls)
foreign_prefetch() {
  command -v pacman >/dev/null 2>&1 || return 0
  FOREIGN_CACHING=1
  foreign_stamp; FOREIGN_CACHE_STAMP=$FOREIGN_STAMP
  exec {FOREIGN_FD}< <(pacman -Qmq 2>/dev/null; printf '\n=%s\n' "$?")
}

load_foreign_package_names() {
  local out="" name
  [ "$FOREIGN_PACKAGE_QUERY" = unknown ] || return 0
  FOREIGN_PACKAGE_QUERY=failed
  command -v pacman >/dev/null 2>&1 || return 0
  if [ -n "$FOREIGN_FD" ]; then
    out=$(cat <&"$FOREIGN_FD")
    exec {FOREIGN_FD}<&-
    FOREIGN_FD=""
    case $out in
      *$'\n=0') out=${out%$'\n=0'}; FOREIGN_CACHE=$out ;;
      *) out=""; FOREIGN_CACHE_STAMP="" ;;   # failed: ask again below
    esac
  else
    FOREIGN_STAMP=""
    [ -z "$FOREIGN_CACHING" ] || foreign_stamp
    if [ -n "$FOREIGN_STAMP" ] && [ "$FOREIGN_STAMP" = "$FOREIGN_CACHE_STAMP" ]; then out=$FOREIGN_CACHE
    else FOREIGN_CACHE_STAMP=""; fi
  fi
  if [ -z "$FOREIGN_CACHE_STAMP" ]; then
    out=$(pacman -Qmq 2>/dev/null) || return 0
    FOREIGN_CACHE=$out; FOREIGN_CACHE_STAMP=$FOREIGN_STAMP
  fi
  FOREIGN_PACKAGE_NAMES=()
  while IFS= read -r name; do
    [[ -n $name ]] && FOREIGN_PACKAGE_NAMES+=("$name")
  done <<<"$out"
  FOREIGN_PACKAGE_QUERY=ok
}

# installed chaotic-aur packages (the package check looks at them too, so an ignore entry may name one)
chaotic_installed_names() {
  local name
  local -A here=()
  has_chaotic || return 0
  command -v pacman >/dev/null 2>&1 || return 0
  while IFS= read -r name; do [[ -z $name ]] || here[$name]=1; done < <(pacman -Qq 2>/dev/null)
  while IFS= read -r name; do
    [[ -z $name || -z ${here[$name]-} ]] || printf '%s\n' "$name"
  done < <(pacman -Slq "${ATOLL_CHAOTIC_REPO:-chaotic-aur}" 2>/dev/null)
}

# list_match_count KEY PATTERNS -> LM_COUNT ("?" if the live inventory is unavailable)
list_match_count() {
  local key=$1 patterns=$2 cache_key matched_total=0 name
  local -a names=() matched_names=()
  cache_key="$key|$patterns"
  if [ -n "${LIST_MATCH_CACHE[$cache_key]+x}" ]; then
    LM_COUNT=${LIST_MATCH_CACHE[$cache_key]}
    LM_NAMES=${LIST_MATCH_NAMES_CACHE[$cache_key]}
    return 0
  fi
  if [ -z "$patterns" ]; then
    LM_COUNT=0; LM_NAMES=""
    LIST_MATCH_CACHE[$cache_key]=0; LIST_MATCH_NAMES_CACHE[$cache_key]=""
    return 0
  fi
  case "$key" in
    au.keep|au.allow)
      load_active_service_names
      if [ "$ACTIVE_SERVICE_QUERY" != ok ]; then LM_COUNT='?'; LM_NAMES=""; else
        names=("${ACTIVE_SERVICE_NAMES[@]}")
        for name in "${names[@]}"; do
          if svc_matches "$name" "$patterns"; then
            matched_total=$((matched_total + 1)); matched_names+=("$name")
          fi
        done
        LM_COUNT=$matched_total
        LM_NAMES="${matched_names[*]}"
      fi ;;
    ab.pkgs)
      load_foreign_package_names
      if [ "$FOREIGN_PACKAGE_QUERY" != ok ]; then LM_COUNT='?'; LM_NAMES=""; else
        for name in ${FOREIGN_PACKAGE_NAMES[@]+"${FOREIGN_PACKAGE_NAMES[@]}"}; do
          case "$name" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) continue ;; esac
          ab_mode_in "$name" "$patterns" || continue
          matched_total=$((matched_total + 1))
          [ "$AM" = normal ] && matched_names+=("$name") || matched_names+=("$name:$AM")
        done
        LM_COUNT=$matched_total
        LM_NAMES="${matched_names[*]}"
      fi ;;
    ck.ignore)
      load_foreign_package_names
      if [ "$FOREIGN_PACKAGE_QUERY" != ok ]; then LM_COUNT='?'; LM_NAMES=""; else
        names=("${FOREIGN_PACKAGE_NAMES[@]}")
        # '*' is the inventory shown in the editor: foreign packages only
        if [ "$patterns" != '*' ]; then
          while IFS= read -r name; do [ -z "$name" ] || names+=("$name"); done < <(chaotic_installed_names)
        fi
        for name in "${names[@]}"; do
          if list_matches_name "$name" "$patterns"; then
            matched_total=$((matched_total + 1)); matched_names+=("$name")
          fi
        done
        LM_COUNT=$matched_total
        LM_NAMES="${matched_names[*]}"
      fi ;;
    *) LM_COUNT=0; LM_NAMES="" ;;
  esac
  LIST_MATCH_CACHE[$cache_key]=$LM_COUNT
  LIST_MATCH_NAMES_CACHE[$cache_key]=$LM_NAMES
}

# opts_arr IDX -> OPT: allowed values in the current column (cached)
opts_arr() {
  local key="$1|${COL:-0}"
  if [ -z "${OPTC[$key]+x}" ]; then
    if on_service "$1"; then OPTC[$key]=$(sopts_of "$1"); else OPTC[$key]=$(opts_of "$1"); fi
  fi
  read -ra OPT <<<"${OPTC[$key]}"
}

# 0 = at least one built-in protected service is missing from the list $1
keep_missing() {
  local p; local -a have=() def=()
  read -ra have <<<"$1"; read -ra def <<<"$SERVICES_KEEP_DEFAULT"
  for p in "${def[@]}"; do
    [[ " ${have[*]} " == *" $p "* || " ${have[*]} " == *" $p.service "* ]] || return 0
  done
  return 1
}

# do the package-check options matter here? (AUR in some mode, or chaotic-aur packages that are checked)
ck_relevant() { [ "$F_AURM" = yes ] || [ "$F_AURS" = yes ] || { [ "$F_CHA" = yes ] && has_chaotic; }; }

# item_idle IDX -> IDLE: why the option has nothing to act on on this machine (empty = it has). Only a hint:
# the row is greyed out, the option still works and applies as soon as such packages are installed.
IDLE=""
item_idle() {
  local aur=0 cha=0 w key=${K[$1]}
  IDLE=""
  case "$key" in
    nt.hook)
      if ! hook_check; then
        if [ "$HOOK_STATE" = none ]; then IDLE="there is no $NOTIFY_HOOK"
        else IDLE="$NOTIFY_HOOK is not run: $HOOK_WHY"; fi
      fi ;;
    au.libs)
      libs_ready || IDLE="pax-utils is not installed (optional dependency)" ;;
    au.newsfail)
      local n=${KIDX[au.news]-}
      if [ -n "$n" ] && [ "${VS[n]:-${V[n]}}" = skip ]; then IDLE="Arch Linux news is set to skip"; fi ;;
    aur.enable)
      has_aur_pkgs || IDLE="no AUR package is installed here" ;;
    up.minbat|ab.minbat)
      w=${KIDX[${key%.*}.ac]-}
      if [ -n "$w" ] && [ "${V[w]}" = yes ]; then IDLE="\"${TI[w]}\" is yes"; fi ;;
    ab.cpucore|ab.cputotal|ab.cpuwin)
      w=${KIDX[ab.cpuwait]-}
      if [ -n "$w" ] && [ "${V[w]}" != yes ]; then IDLE="\"Wait for a quiet CPU\" is no"; fi ;;
    ai.update)
      ai_backend
      [ -n "$AI_TOOL" ] || IDLE="Shelly is not installed (optional dependency; AppImages are updated with shelly upgrade appimage)" ;;
    ck.chaotic)
      has_chaotic_pkgs || IDLE="no package from chaotic-aur is installed here" ;;
    ck.scan|ck.atoll|ck.vaur)
      { [ "$F_AURM" = yes ] || [ "$F_AURS" = yes ]; } && has_aur_pkgs && aur=1
      [ "$F_CHA" = yes ] && has_chaotic_pkgs && cha=1
      if [ "$aur" = 0 ] && [ "$cha" = 0 ]; then IDLE="no checked AUR / chaotic-aur package is installed here"; fi ;;
  esac
  if [ -z "$IDLE" ] && [ "${K[$1]}" = ck.scan ] && ! command -v "${AURCK_SCAN_BIN:-aur-scan}" >/dev/null 2>&1; then
    IDLE="aur-scanner is not installed (its command is aur-scan)"
  fi
  return 0
}

# ---- auto-build risk is rated per package: source, kind, scan, mode, cooldown
# abv KEY -> AV: value of an option; the value risk_of is rating (RK = RVAL) wins over the stored one
AV=""; PL=0; LL=0; ABSUM=""
abv() {
  local i
  if [ "$1" = "${RK-}" ]; then AV=${RVAL-}; return 0; fi
  AV=""; i=${KIDX[$1]-}
  [ -z "$i" ] || AV=${V[i]}
  return 0
}

# 0 = automatic builds take their files from VAUR
abr_vaur() { abv ab.source; [ "$AV" != aur ]; }

# 0 = aur-scanner is on and the package (or list entry) $1 is not excluded from it (ck.ignore)
abr_scanned() {
  local t=$1 p
  local -a pats=()
  abv ck.scan; [ "$AV" = yes ] || return 1
  command -v "${AURCK_SCAN_BIN:-aur-scan}" >/dev/null 2>&1 || return 1   # not installed = built unscanned
  abv ck.ignore
  read -ra pats <<<"$AV"
  for p in "${pats[@]}"; do
    if [[ $p =~ $CK_SUFFIX_RE ]]; then
      [[ ${p##*:} == *scan* ]] || continue
      p=${p%:*}
    fi
    if [[ $t == $p || $p == $t ]]; then return 1; fi
  done
  return 0
}

# abr_pkg NAME MODE -> PL
# a local package with a folder (aau --local-add)
abr_local() {
  awk -v n="$1" '$1 == n && NF > 1 { f = 1 } END { exit !f }' "${AAU_LOCAL_CONF:-/etc/aau/local-packages}" 2>/dev/null
}
abr_pkg() {
  local cd vaur=0 gates=1 scan=0
  abr_vaur && vaur=1
  [ "$2" != relaxed ] || gates=0
  abr_scanned "$1" && scan=1
  if abr_local "$1"; then
    # nobody reviews the source: medium at best; the recipe itself needs your review
    PL=3
    abv ab.cooldown; cd=$AV
    [[ $cd =~ ^[0-9]+$ ]] || cd=0
    if [ "$((10#$cd))" -ge 3 ] && [ "$scan" = 1 ]; then PL=2; fi
  elif [[ $1 == *-git ]]; then
    # nobody reviews the upstream code: medium at best
    abv ab.cooldown; cd=$AV
    [[ $cd =~ ^[0-9]+$ ]] || cd=0
    PL=3
    if [ "$gates" = 1 ] && [ "$((10#$cd))" -ge 3 ] && { [ "$vaur" = 1 ] || [ "$scan" = 1 ]; }; then PL=2; fi
  elif [ "$vaur" = 1 ]; then PL=$((2 - gates))
  elif [ "$gates" = 1 ] && [ "$scan" = 1 ]; then PL=2
  else PL=3
  fi
  return 0
}

# 0 = the service builds package $1 (same classification as the engine); AM = its mode
abr_listed() {
  case "$1" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) return 1 ;; esac
  abv ab.pkgs
  ab_mode_in "$1" "$AV"
}

# LL: the worst checked package. Cached by every value the rating reads: the menu asks for it several times per
# frame, and a long package list made moving between the options slow. The key holds the values, so it never goes stale.
declare -A ABLC=()
abr_list() {
  local t k="" v
  local -a a=()
  LL=0
  for v in ab.pkgs ab.source ab.cooldown ck.scan ck.ignore; do abv "$v"; k+="$AV|"; done
  if [ -n "${ABLC[$k]+x}" ]; then LL=${ABLC[$k]}; return 0; fi
  abv ab.pkgs
  read -ra a <<<"$AV"
  for t in ${a[@]+"${a[@]}"}; do
    abr_listed "${t%%:*}" || continue
    abr_pkg "${t%%:*}" "$AM"
    [ "$LL" -ge "$PL" ] || LL=$PL
  done
  ABLC[$k]=$LL
  return 0
}

# 0 = every installed AUR / chaotic-aur package is built by the service from VAUR
abr_all_vaur() {
  local name
  abv ab.enable
  [ "$AV" = yes ] && [ "$F_AURS" = yes ] && abr_vaur || return 1
  if [ "$F_CHA" = yes ] && has_chaotic_pkgs; then return 1; fi
  load_foreign_package_names
  [ "$FOREIGN_PACKAGE_QUERY" = ok ] && [ "${#FOREIGN_PACKAGE_NAMES[@]}" -gt 0 ] || return 1
  for name in "${FOREIGN_PACKAGE_NAMES[@]}"; do
    abr_listed "$name" || return 1
  done
  return 0
}

# ABSUM: what the auto-build risk comes from (installed packages of the lists)
abr_summary() {
  local name src=VAUR total=0 git=0 noscan=0
  ABSUM=""
  [ "$F_AB" = yes ] && [ "$F_AURS" = yes ] || return 0
  load_foreign_package_names
  [ "$FOREIGN_PACKAGE_QUERY" = ok ] || return 0
  abr_vaur || src=AUR
  for name in "${FOREIGN_PACKAGE_NAMES[@]}"; do
    abr_listed "$name" || continue
    [[ $name != *-git ]] || git=$((git + 1))
    total=$((total + 1))
    abr_scanned "$name" || noscan=$((noscan + 1))
  done
  [ "$total" -gt 0 ] || return 0
  ABSUM="auto-build: $total $src"
  [ "$git" = 0 ] || ABSUM+=", $git -git (upstream not reviewed)"
  [ "$noscan" = 0 ] || ABSUM+=", $noscan without scan"
  return 0
}

# risk_of IDX [VALUE] -> RISK (VALUE defaults to the service value of a split item, else the normal one)
# "Packages" also edits ck.ignore, which has no row of its own: its risk counts there.
risk_of() {
  risk_of_value "$@"
  if [ "${K[$1]}" = ab.pkgs ] && [ "$RISK" -lt 1 ]; then
    abv ck.ignore
    [ -z "$AV" ] || RISK=1
  fi
  return 0
}
risk_of_value() {
  local i=$1 v k abi ab=yes svc=0 n nv RK RVAL
  if [ $# -ge 2 ]; then v=$2; [ "${COL:-0}" = 1 ] && svc=1
  elif [ -n "${VS[i]-}" ]; then v=${VS[i]}; svc=1
  else v=${V[i]}; fi
  k=${K[i]}; RISK=0; RK=$k; RVAL=$v
  if [ "$k" = au.allow ]; then
    case " $v " in *" * "*|*" *.service "*) RISK=3 ;; "  ") ;; *) RISK=1 ;; esac
    return 0
  fi
  if [ "$k" = au.keep ]; then if keep_missing "$v"; then RISK=1; fi; return 0; fi
  case "$k" in
    ab.pkgs|ab.cooldown|ab.deps)   # without auto-build these lists do nothing
      abi=${KIDX[ab.enable]-}
      [ -n "$abi" ] && ab=${V[abi]}
      [ "$ab" = yes ] || return 0 ;;
  esac
  case "$k:$v" in
    au.services:all) if [ "$svc" = 1 ]; then RISK=3; else RISK=1; fi; return 0 ;;
    au.reboot:yes)   if [ "$svc" = 1 ]; then RISK=3; else RISK=2; fi; return 0 ;;
    nt.level:alert) RISK=1; return 0 ;;
    nt.hook:only)   RISK=1; return 0 ;;
    nt.pacwarn:no)  RISK=1; return 0 ;;
    nt.enable:no|nt.needs:no|nt.failed:no|nt.refused:no) RISK=2; return 0 ;;
    nt.stale:0) RISK=1; return 0 ;;
  esac
  # "no" on a check is a risk only where there is something to check
  case "$k:$v" in
    ck.scan:no|ck.atoll:no|ck.vaur:no) ck_relevant || return 0 ;;
    ck.chaotic:no)          has_chaotic || return 0 ;;
  esac
  case "$k:$v" in
    ab.cooldown:*)
      if [[ $v =~ ^[0-9]+$ ]]; then
        if [ "$v" -eq 0 ]; then
          if abr_vaur; then RISK=1; else RISK=2; fi
        elif [ "$v" -lt 3 ]; then RISK=1
        fi
      fi ;;
    ab.enable:yes)
      # the switch has no level of its own: it is as risky as the worst package it builds
      abr_list; RISK=$LL ;;
    ab.pkgs:?*) abr_list; RISK=$LL ;;
    ab.deps:yes)     if abr_vaur; then RISK=1; else RISK=2; fi ;;
    ck.vaur:no)      if abr_all_vaur; then RISK=1; else RISK=2; fi ;;
    ck.scan:no)
      # installed packages are covered by the VAUR check, or all of them are built from VAUR
      abv ck.vaur
      if [ "$AV" = yes ] || abr_all_vaur; then RISK=1; else RISK=2; fi ;;
    pm.install:yes)
      # low while the news are read (stop / ask), medium when the update goes on without that (warn / skip)
      RISK=1; n=${KIDX[au.news]-}; nv=""
      if [ -n "$n" ]; then
        if [ "$svc" = 1 ]; then nv=${VS[n]:-${V[n]}}; else nv=${V[n]}; fi
      fi
      case "$nv" in warn|skip) RISK=2 ;; esac ;;
    pm.pgp:yes|pm.hold:yes|pm.conflict:yes|pr.noreview:yes)
      RISK=3 ;;
    au.news:skip|pm.replace:yes|pm.remove:yes|au.orphans:yes|pm.ignore:yes|ck.chaotic:no|x.*:yes|x.*:no|hm.none:go)
      RISK=2 ;;
    au.news:warn|pm.delete:yes|ab.source:aur|ck.atoll:no|fp.update:yes|ai.update:yes|au.services:smart|pm.skip:yes|ck.ignore:?*|hm.partial:go|hm.api:go|hm.none:warn)
      RISK=1 ;;
  esac
  return 0
}

# risk_set LEVEL -> RCOL, RLAB, RBAR (dot for safe, otherwise bars; the shape carries the level too,
# so it still reads with NO_COLOR). Cached per level.
risk_set() {
  local l=$1 j b
  RLAB=${RISK_LABEL[l]}
  if [ -z "${RBC[l]+x}" ]; then
    case "$l" in 1) RCC[l]=$BLU ;; 2) RCC[l]=$YEL ;; 3) RCC[l]=$RED ;; *) RCC[l]=$DIM ;; esac
    if [ "$l" -eq 0 ]; then
      RBC[l]="${DIM}·  ${R}"
    else
      b=${RCC[l]}$B
      for ((j = 1; j <= 3; j++)); do
        if [ "$j" -le "$l" ]; then b+="▮"; else b+="▯"; fi
      done
      RBC[l]=$b$R
    fi
  fi
  RCOL=${RCC[l]}; RBAR=${RBC[l]}
}

# counts of the shown options per level (RT[0..3]) and the highest level (RTMAX)
risk_totals() {
  local i abmax=-1
  RT=(0 0 0 0); RTMAX=0
  for ((i = 0; i < ${#K[@]}; i++)); do
    item_shown "$i" || continue
    case "${K[i]}" in pr.*|x.paru.*) continue ;; esac   # paru questions: manual runs only, the service never asks them
    risk_of "$i"
    # the auto-build options describe one thing: counted once, at the highest level among them
    if [[ ${K[i]} == ab.* ]]; then
      [ "$RISK" -le "$abmax" ] || abmax=$RISK
      continue
    fi
    RT[RISK]=$((RT[RISK] + 1))
    [ "$RISK" -le "$RTMAX" ] || RTMAX=$RISK
  done
  if [ "$abmax" -ge 0 ]; then
    RT[abmax]=$((RT[abmax] + 1))
    [ "$abmax" -le "$RTMAX" ] || RTMAX=$abmax
  fi
  return 0
}

# the overall line (RHDR). It rates the service; "manual: HIGH" is added for unreviewed AUR builds in manual runs
risk_header() {
  local p="" l i m=""
  i=${KIDX[pr.noreview]--1}
  if [ "$i" -ge 0 ] && [ "${V[i]}" = yes ] && item_shown "$i"; then
    risk_set 3; m="   ${RCOL}${B}manual: ${RLAB^^}${R}"
  fi
  if [ "$F_SVC" != yes ]; then
    RHDR=" Risk: ${DIM}n/a - the service is off (General tab: Automatic updates)${R}$m"
    return 0
  fi
  risk_totals
  for l in 3 2 1; do
    [ "${RT[l]}" -gt 0 ] || continue
    risk_set "$l"
    p+="${p:+ · }${RCOL}${RT[l]} ${RISK_LABEL[l]}${R}"
  done
  p+="${p:+ · }${DIM}${RT[0]} safe${R}"
  risk_set "$RTMAX"
  abr_summary
  RHDR=" Risk: ${RBAR} ${RCOL}${B}${RLAB^^}${R}$m   ${p}   ${DIM}(service profile${ABSUM:+; $ABSUM})${R}"
}

# one line: the risk of every value of item $1 (the current one in bold) -> RVL
risk_values_line() {
  local i=$1 cur="" j out="" b=""
  local -a labs=() vals=()
  if [ "${T[i]}" = text ]; then
    case "${K[i]}" in
      svc.every|svc.bootdelay|au.keepn|ab.minmem|ab.cpucore|ab.cputotal|ab.cpuwin|ab.retry|ab.timeout|up.hours|up.minbat|ab.minbat) labs=(any); vals=(1h); cur=any ;;
      ab.cooldown) labs=("0-2 days" "3+ days"); vals=(0 3)
                   if [[ ${V[i]} =~ ^[0-9]+$ ]] && [ "${V[i]}" -lt 3 ]; then cur="0-2 days"; else cur="3+ days"; fi ;;
      au.keep)     labs=("all kept" "some removed"); vals=("$SERVICES_KEEP_DEFAULT" "x")
                   if keep_missing "${V[i]}"; then cur="some removed"; else cur="all kept"; fi ;;
      *)           labs=(empty entries); vals=("" "${V[i]:-x}")
                   if [ -z "${V[i]}" ]; then cur=empty; else cur=entries; fi ;;
    esac
  else
    opts_arr "$i"; labs=("${OPT[@]}"); vals=("${OPT[@]}")
    colv "$i"; cur=$CV
  fi
  RVMAX=0
  for ((j = 0; j < ${#labs[@]}; j++)); do
    risk_of "$i" "${vals[j]}"; risk_set "$RISK"
    [ "$RISK" -le "$RVMAX" ] || RVMAX=$RISK
    b=""; [ "${labs[j]}" = "$cur" ] && b=$B
    out+="${out:+   }${b}${labs[j]}${R} ${RBAR} ${RCOL}${RLAB}${R}"
  done
  RVL="  ${DIM}Risk by value:${R}  $out"
}

# why it is risky (text of the risky value); empty = nothing to say
risk_warning() {
  case "$1" in
    pm.install)  echo "yes = the service installs updates without you reading the package list" ;;
    pm.pgp)      echo "a wrong key lets attackers sign malicious packages. yes = imports ANY key unattended" ;;
    pm.replace)  echo "yes = an installed package is replaced by another one unattended" ;;
    pm.remove)   echo "yes = pacman removes packages unattended (needed when orphans = yes)" ;;
    pm.hold)     echo "yes = removes system-critical (HoldPkg) packages unattended: can BREAK the system" ;;
    pm.ignore)   echo "yes = overrides your own IgnorePkg rule unattended" ;;
    pm.conflict) echo "yes = removes an installed package unattended to resolve the conflict" ;;
    pm.delete)   echo "yes = deletes the corrupted file unattended; the cause (disk, mirror) stays unknown" ;;
    pm.skip)     echo "yes = packages that cannot be upgraded safely are left out of the upgrade unattended" ;;
    au.orphans)  echo "yes = orphans and their dependencies are removed unattended" ;;
    au.reboot)   echo "yes = the computer reboots after a kernel update (service: 60 s countdown, can be cancelled)" ;;
    au.news)     echo "warn/skip = updates go on even if an unread news item needs manual steps first (warn also tells you)" ;;
    au.newsfail) echo "warn = the update goes on although unread Arch news could not be checked" ;;
    au.services) echo "all = every service on old code is restarted, also display manager and network (can log you out)" ;;
    au.allow)    echo "exceptions override the protected list; * restarts everything (can log you out)" ;;
    au.keep)     echo "a name removed from this list may be restarted by smart: display manager, login, network, ssh" ;;
    fp.update)   echo "yes = Flatpak apps are updated unattended" ;;
    ai.update)   echo "yes = AppImages are replaced by newer builds unattended: no sandbox, no review by aau" ;;
    opt.hm)      echo "yes = aau changes the mirror lists (#UH#) as root before and after the update" ;;
    ck.scan)     echo "no = AUR / chaotic-aur packages are NOT security-scanned before the update" ;;
    ck.atoll)    echo "no = the Atoll mirror check is skipped: nobody checks the package still exists there" ;;
    ck.vaur)     echo "no = installed packages are not checked against VAUR: one it lists as unsafe or held is not held back by this check" ;;
    ck.chaotic)  echo "no = chaotic-aur packages are NOT checked and never held back by the AUR check" ;;
    ck.ignore)   echo "listed packages skip the Atoll, VAUR and aur-scanner checks, or only those named after the colon" ;;
    pr.noreview) echo "yes = AUR build files are not shown: new or malicious build code runs without you reading it" ;;
    ab.enable)   echo "yes = the service builds and installs AUR updates as root WITHOUT your review of the build files" ;;
    ab.pkgs)     echo "every checked package is built and installed unattended; nobody reviews the upstream code of -git packages, and relaxed skips the baseline and package checks, and a skipped check (—) does not look at the package: build only what you trust" ;;
    ab.deps)     echo "yes = the service installs repo packages a build file asks for, as root, unreviewed" ;;
    ab.cooldown) echo "a short cooldown leaves little time for others to notice a bad AUR update" ;;
    nt.hook)     echo "only = no desktop: if the hook fails, you see it only in aau logs" ;;
    nt.pacwarn)  echo "no = pacman's plain warning: lines are not reported (only ==> WARNING/ERROR and error: count)" ;;
    nt.level)    echo "alert hides routine update results and reminders; needs-you and failure alerts stay visible" ;;
    nt.enable|nt.needs|nt.failed|nt.refused) echo "no can hide an update that stopped, failed or was refused by the AUR safety checks" ;;
    nt.stale)    echo "0 disables the warning when no service run has succeeded for a long time" ;;
    ab.source)   echo "aur = AUR packages are taken without the VAUR review" ;;
    hm.partial)  echo "go/warn = update goes on although some mirror lists could not be made safe" ;;
    hm.none)     echo "go/warn = update goes on with no verified mirror for the affected repositories" ;;
    hm.api)      echo "go/warn = the update goes on without a mirror check because the status could not be downloaded" ;;
    x.*)         echo "rare question you do not know: yes/no answers it blindly. Safe choice: ask" ;;
  esac
}

# the 3 risk lines under the description: appended to PANE (values, reason, mitigation)
pane_risk() {
  local i=$1 k w note="" abi ab=yes lvl
  k=${K[i]}
  risk_values_line "$i"
  colv "$i"; risk_of "$i" "$CV"; lvl=$RISK; PLVL=$lvl
  risk_set "$lvl"
  if [ -z "${RWC[$i]+x}" ]; then RWC[$i]=$(risk_warning "$k"); fi
  w=${RWC[$i]}
  if [ "$lvl" -gt 0 ]; then
    RREASON="  ${RCOL}${B}RISK ${RLAB^^}:${R} ${RCOL}${w}${R}"
  else
    RREASON="  ${DIM}Risk: none with this value${w:+  ·  watch out: $w}${R}"
  fi
  case "$k" in
    ab.pkgs|ab.cooldown)
      abi=${KIDX[ab.enable]-}
      [ -n "$abi" ] && ab=${V[abi]}
      [ "$ab" = yes ] || note="Note: no effect while \"Build AUR updates automatically\" is no" ;;
  esac
  if [ -z "$note" ]; then
    case "$k" in
      ab.deps)   note="Only repo packages (pacman -S --asdeps, your Install-updates rule applies); make dependencies stay installed and show up as orphans" ;;
      ab.enable) note="Mitigation: refused on new maintainer, new source host, new or changed .install, cooldown, aur-scanner finding; no network while compiling. Only the host of a source is compared, not its path: a new repository on the same host passes (cooldown and aur-scanner are the other gates)" ;;
      ab.pkgs)   note="Mitigation: only updates of installed packages, never new ones. strict adds an exact recipe check; -git: https git sources only, the upstream code is not reviewed" ;;
      ck.ignore) note="Mitigation: the baseline, maintainer, source-host, .install and cooldown gates of auto-build still apply" ;;
      au.pacnew)  note="Service: notify (recommended) skips the files and the run goes on, you are reminded; no skips them silently; stop ends the run (exit 3) every round until you merge them with aau" ;;
      pm.install) note="Service: stop ends the run before the install and notifies you; yes installs unattended" ;;
      au.orphans) note="yes (manual or service) also sets Let pacman remove packages = yes in the same column" ;;
      au.keepn)   note="One value for both modes. It counts only while \"Delete old downloaded packages\" is on in a mode; 1 = no downgrade from the cache (aau --rollback needs the old files)" ;;
      au.keep)    note="One list for both modes. It counts only while a restart setting (Manual or Automatic) is smart" ;;
      ab.minmem)  note="Postponed, not failed: while less memory is available the build waits and the service looks again after the retry interval. Memory used for caching counts as available. 0 = no check" ;;
      ab.cpuwait) note="Postponed, not failed: nothing is recorded as a failure and no notification is sent. Builds that do start run with the Build priority setting" ;;
      up.minbat)  note="Counts only on battery power: a desktop, or a laptop on the charger, is never held back. The update is postponed, not failed, and tried again in the next round. A manual aau run ignores it" ;;
      ab.prio)    note="Automatic builds only. idle and low weigh the whole build against your programs (aaubuild.slice); nice alone does that only inside one group of processes" ;;
      ab.timeout) note="Per package, compiling only. A stopped build is tried again after 6 hours, like any failed one" ;;
      ab.ac)      note="Postponed, not failed: nothing is recorded as a failure and no notification is sent. Repository updates are governed by When to update, not by this" ;;
      ab.minbat)  note="Matters only with Build only on AC power = no. Postponed, not failed: the service looks again after the retry interval" ;;
      ab.retry)   note="Between rounds the agent only measures CPU and memory; the update round itself starts when the machine is quiet (and never later than the regular interval)" ;;
      ai.update)  note="Runs shelly upgrade appimage as your user after the Flatpak step; pending updates are counted, the notification lists what was updated, the output is in the run log, a failure is a warning in the notification. Separate values for Manual and Automatic. Shelly is the only tool for now" ;;
      aur.enable) note="Separate values: AUR can be on in manual runs (paru, review) and off in the service; counts only while AUR / local package support (General) is yes" ;;
    esac
  fi
  item_idle "$i"
  [ -z "$IDLE" ] || note="Idle: $IDLE. It still works: it applies once that changes${note:+  ·  $note}"
  item_warn "$i"
  PANE+=("$RVL" "$RREASON" "${note:+  ${DIM}${note}${R}}" "${IW:+  ${YEL}${B}⚠${R} ${YEL}${IW}${R}}")
}

# ====================================================================== tabs: layout and rows
# section titles (cached): key = "<tab>.<section>"
section_title() {
  case "$1" in
    general.service)   echo "automatic updates   (turn it on to get the Automatic tab)" ;;
    general.check)     echo "safety check of AUR packages   (AUR / chaotic-aur; before every update)" ;;
    general.mirrors)   echo "mirrors" ;;
    general.aur)       echo "AUR   (master switch for both modes: no = no AUR at all, in the service and in manual runs)" ;;
    general.upgrade)   echo "repository updates   (one value for both modes)" ;;
    general.cache)     echo "downloaded packages   (one value for both modes; counts while \"Delete old downloaded packages\" is on)" ;;
    general.restart)   echo "services to restart   (used when set to smart)" ;;
    general.display)   echo "screen output   (how a run looks)" ;;
    general.config)    echo "configuration menu" ;;
    general.desktop)   echo "menu shortcuts and tray   (application menu; tray icon at login)" ;;
    service.run)       echo "schedule and sources   (when it runs and what it updates)" ;;
    service.update)    echo "update   (what the service answers during an update)" ;;
    service.questions) echo "pacman questions   (what the service answers when pacman asks)" ;;
    service.cleanup)   echo "cleanup   (after the update: orphans, cache, pacnew, Flatpak)" ;;
    service.autobuild) echo "automatic AUR builds   (the service builds allowlisted AUR updates itself)" ;;
    service.autoupd)   echo "when to update   (hours, metered connection, battery; a manual run is never held back)" ;;
    service.autowhen)  echo "when to build   (a build starts only while the machine is quiet; otherwise it waits)" ;;
    notifications.notify) echo "service notifications   (apply when saved)" ;;
    manual.update)     echo "update   (what an update run does when you run aau)" ;;
    manual.questions)  echo "pacman questions   (what aau answers when pacman asks)" ;;
    manual.cleanup)    echo "cleanup   (after the update: orphans, cache, pacnew, Flatpak)" ;;
    manual.aur)        echo "AUR   (paru in manual runs; AUR updates here is for manual runs only)" ;;
    service.mirrors)   echo "mirror problems   (what the service does when hm finds a problem)" ;;
    manual.mirrors)    echo "mirror problems   (what aau does when hm finds a problem)" ;;
    advanced.rare)     echo "rarely seen questions   (one value for both modes; safe to ignore)" ;;
    *)                 echo "$1" ;;
  esac
}
sec_title() { [ -n "${STC[$1]+x}" ] || STC[$1]=$(section_title "$1"); ST=${STC[$1]}; }

# Desktop choices. The packaged launchers (/usr/share/applications, /etc/xdg/autostart) belong to pacman and are never
# deleted or edited here: that shows up in pacman -Qk and is undone by the next upgrade. A launcher that is switched off
# is hidden by a same-named override in /usr/local/share/applications (it comes first in XDG_DATA_DIRS, and
# Hidden=true means "not there"). The tray cannot be overridden system-wide, so aau-tray --autostart reads desk.tray itself.
DESK_OVERRIDE_MARK='X-AAU-Override=true'

sync_desktop_entries_at() { # templates overrides packaged-apps autostart
  local templates=$1 over=$2 apps=$3 autostart=$4
  local j i key file value dest
  local -a keys=(desk.aau desk.config desk.logs desk.tray)
  local -a files=(aau.desktop aau-config.desktop aau-logs.desktop aau-tray.desktop)
  [ -d "$templates" ] || {
    echo "aau-config: desktop templates are missing; reinstall the package: ./install.sh" >&2
    return 1
  }
  for ((j = 0; j < ${#keys[@]}; j++)); do
    key=${keys[j]}; file=${files[j]}
    i=$(idx_of "$key")
    [ "$i" -ge 0 ] || { echo "aau-config: missing desktop setting: $key" >&2; return 1; }
    value=${V[i]}
    case "$value" in yes|no) ;; *) echo "aau-config: invalid value for $key: $value" >&2; return 1 ;; esac
    # the packaged file always stays; one that an older aau deleted is put back
    dest=$apps/$file; [ "$key" != desk.tray ] || dest=$autostart/$file
    if [ ! -e "$dest" ] && ! as_root install -Dm644 -- "$templates/$file" "$dest"; then
      echo "aau-config: could not restore $dest" >&2
      return 1
    fi
    [ "$key" != desk.tray ] || continue   # the tray reads desk.tray itself (aau-tray --autostart)
    dest=$over/$file
    if [ "$value" = no ]; then
      if [ -e "$dest" ] && ! grep -qx -- "$DESK_OVERRIDE_MARK" "$dest" 2>/dev/null; then
        echo "aau-config: $dest is not ours: left alone, $file stays visible" >&2
        continue
      fi
      as_root install -d -m 755 -- "$over" || { echo "aau-config: could not create $over" >&2; return 1; }
      { cat -- "$templates/$file"; printf '\nNoDisplay=true\nHidden=true\n%s\n' "$DESK_OVERRIDE_MARK"; } \
        | as_root tee -- "$dest" >/dev/null && as_root chmod 644 -- "$dest" \
        || { echo "aau-config: could not write $dest" >&2; return 1; }
    elif [ -e "$dest" ] || [ -L "$dest" ]; then
      # only an override of ours goes (never a launcher that merely has the same name)
      if grep -qx -- "$DESK_OVERRIDE_MARK" "$dest" 2>/dev/null; then
        as_root rm -f -- "$dest" || { echo "aau-config: could not remove $dest" >&2; return 1; }
      fi
    fi
  done
  return 0
}

sync_desktop_entries() {
  sync_desktop_entries_at /usr/share/aau/desktop /usr/local/share/applications /usr/share/applications /etc/xdg/autostart
}

declare -A KIDX=()
F_AM=yes; F_AURM=yes; F_AURS=yes; F_CHA=yes; F_AB=no; F_SVC=yes; F_HM=no; F_SM=no; F_NT=yes
RONLY=0   # 1 = the menu shows only options that carry risk (key !)

# reads the switches that decide what is shown and indexes the items by key
set_flags() {
  local i
  F_AM=yes; F_AURM=yes; F_AURS=yes; F_CHA=yes; F_AB=no; F_SVC=yes; F_HM=no; F_SM=no; F_NT=yes; KIDX=()
  for ((i = 0; i < ${#K[@]}; i++)); do
    [[ ${K[i]} == x.* ]] && continue
    KIDX["${K[i]}"]=$i
    case "${K[i]}" in
      aur.master) F_AM=${V[i]} ;;
      aur.enable) aur_master_v; if [ "$AUM" = yes ]; then F_AURM=${V[i]}; F_AURS=${VS[i]:-${V[i]}}; else F_AURM=no; F_AURS=no; fi ;;
      ck.chaotic) F_CHA=${V[i]} ;;
      ab.enable)  F_AB=${V[i]} ;;
      svc.enable) F_SVC=${V[i]} ;;
      opt.hm)     F_HM=${V[i]} ;;
      nt.enable)  F_NT=${V[i]} ;;
      au.services) if [ "${V[i]}" = smart ] || [ "${VS[i]-}" = smart ]; then F_SM=yes; fi ;;
    esac
  done
  return 0
}

# AUR off in a mode hides the AUR items of that mode. The package check items stay while AUR or chaotic-aur is on.
item_shown() {
  case "${K[$1]}" in
    nt.enable)       [ "$F_SVC" = yes ] ;;
    nt.*)            [ "$F_SVC" = yes ] && [ "$F_NT" = yes ] ;;
    au.keep|au.allow) [ "$F_SM" = yes ] ;;
    fp.update|au.flatpak) command -v flatpak >/dev/null 2>&1 ;;
    aur.enable)      [ "$F_AM" = yes ] ;;
    hm.*)            [ "$F_HM" = yes ] ;;
    ab.enable)       [ "$F_SVC" = yes ] && [ "$F_AURS" = yes ] ;;
    # "Packages": in the general tab also without auto-build, the checks of a package are chosen there
    ab.pkgs)         if [ "$TABID" = general ]; then item_shown "${KIDX[ck.ignore]}"
                     else [ "$F_SVC" = yes ] && [ "$F_AURS" = yes ] && [ "$F_AB" = yes ]; fi ;;
    ab.source)       [ "$F_AM" = yes ] ;;   # manual runs and the AUR/Local tab use it too, not only auto-build
    ab.*)            [ "$F_SVC" = yes ] && [ "$F_AURS" = yes ] && [ "$F_AB" = yes ] ;;
    pr.*|x.paru.*)   [ "$F_AURM" = yes ] ;;
    ck.atoll|ck.vaur|ck.scan|ck.ignore)
                     [ "$F_AURM" = yes ] || { [ "$F_SVC" = yes ] && [ "$F_AURS" = yes ]; } || [ "$F_CHA" = yes ] ;;
    *) return 0 ;;
  esac
}

# Options whose controlling switch is shown in the same section are indented beneath it.
item_nested() {
  case "${K[$1]}" in
    ab.pkgs)         [ "$TABID" != general ]; return ;;
    nt.enable|ab.enable|aur.enable|ab.ac|ab.minbat|ab.minmem|ab.cpuwait|ab.retry) return 1 ;;
    nt.*|ab.*|pr.noreview) return 0 ;;
    *) return 1 ;;
  esac
}

# shown in the menu: item_shown, and with "risks only" (!) also a risk above safe (in the current column)
item_visible() {
  item_shown "$1" || return 1
  if [ "${RONLY:-0}" = 1 ]; then
    colv "$1"; risk_of "$1" "$CV"
    [ "$RISK" -ge 1 ] || return 1
  fi
  return 0
}

# rows of the current tab: RTYPE h (section header, RREF "<tab>.<section>") / i (item, RREF index)
build_rows() {
  RTYPE=(); RREF=(); ITEMROWS=()
  local sec k i var first=1
  local -a ids=()
  if [ "$TABID" = service ]; then COL=1; else COL=0; fi
  set_flags
  if [ "$TABID" = advanced ]; then
    for ((i = 0; i < ${#K[@]}; i++)); do
      [ "${L[i]}" = a ] && item_visible "$i" || continue
      if [ "$first" = 1 ]; then RTYPE+=(h); RREF+=("advanced.rare"); first=0; fi
      ITEMROWS+=("${#RTYPE[@]}"); RTYPE+=(i); RREF+=("$i")
    done
    return 0
  fi
  var=TAB_SECS_$TABID
  for sec in ${!var}; do
    ids=()
    for k in ${SECKEYS["$TABID.$sec"]-}; do
      i=${KIDX[$k]-}; [ -n "$i" ] || continue
      item_visible "$i" || continue
      ids+=("$i")
    done
    [ "${#ids[@]}" -gt 0 ] || continue
    RTYPE+=(h); RREF+=("$TABID.$sec")
    for i in "${ids[@]}"; do
      ITEMROWS+=("${#RTYPE[@]}"); RTYPE+=(i); RREF+=("$i")
    done
  done
  return 0
}

tabs_visible() {
  TABLIST=(general)
  [ "$F_SVC" = yes ] && TABLIST+=(service notifications)
  TABLIST+=(manual advanced)
  return 0
}

tabbar() {
  local t i x=14
  TB=""; TABX=()
  for ((i = 0; i < ${#TABLIST[@]}; i++)); do
    t=${TABLIST[i]}
    TABX+=("$x $((x + ${#TAB_TITLE[$t]} + 3)) $t"); x=$((x + ${#TAB_TITLE[$t]} + 5))
    # the number has the same look as the keys in the help lines (yellow, bold)
    if [ "$t" = "$TABID" ]; then TB+="${CYN}${REV}${B} $((i + 1)) ${TAB_TITLE[$t]} ${R} "
    elif [ "${HOVER-}" = "t:$t" ]; then TB+="${REV}${B} $((i + 1)) ${TAB_TITLE[$t]} ${R} "
    else TB+="${DIM} ${R}${YEL}${B}$((i + 1))${R}${DIM} ${TAB_TITLE[$t]} ${R} "; fi
  done
}

# switch to tab $1 (cursor and scroll of the tab you leave are remembered)
tab_set() {
  local new=$1 n
  [ "$new" = "$TABID" ] && return 0
  TCUR[$TABID]=$CUR; TTOP[$TABID]=$TOP
  TABID=$new
  build_rows
  if [ "${#ITEMROWS[@]}" -eq 0 ] && [ "$RONLY" = 1 ]; then
    RONLY=0; build_rows; MSG="${DIM}no option on this tab carries risk: showing all${R}"
  fi
  CUR=${TCUR[$TABID]:-0}; TOP=${TTOP[$TABID]:-0}
  n=${#ITEMROWS[@]}
  [ "$CUR" -ge "$n" ] && CUR=$((n - 1))
  [ "$CUR" -lt 0 ] && CUR=0
  return 0
}

tab_step() { # +1 / -1
  local n=${#TABLIST[@]} p=0 j
  for ((j = 0; j < n; j++)); do [ "${TABLIST[j]}" = "$TABID" ] && p=$j; done
  tab_set "${TABLIST[$(((p + $1 + n) % n))]}"
}

tab_goto() { # 1-based position among the visible tabs
  local p=$(($1 - 1))
  if [ "$p" -ge 0 ] && [ "$p" -lt "${#TABLIST[@]}" ]; then tab_set "${TABLIST[p]}"; fi
  return 0
}

# ====================================================================== drawing
# pure bash word wrap: wrap_to WIDTH TEXT -> WL
wrap_to() {
  local w=$1 line="" word
  local -a words=()
  WL=()
  read -ra words <<<"$2"
  for word in "${words[@]}"; do
    if [ -z "$line" ]; then line=$word
    elif [ "${line: -1}" = . ] && [ "${#line}" -ge $((w / 3)) ]; then
      WL+=("$line"); line=$word
    elif [ $((${#line} + 1 + ${#word})) -le "$w" ]; then line+=" $word"
    else WL+=("$line"); line=$word; fi
  done
  [ -n "$line" ] && WL+=("$line")
  return 0
}

# list_summary IDX -> LS: short form of a text item (first entries, then "+N more")
list_summary() {
  local i=$1 a=() n max=4 noun=entries matched
  case "${K[i]}" in svc.every|svc.bootdelay|ab.cooldown|au.keepn|nt.warnmax|nt.stale|nt.repeat|nt.remind|ab.minmem|ab.cpucore|ab.cputotal|ab.cpuwin|ab.retry|ab.timeout|up.hours|up.minbat|ab.minbat) LS=${V[i]:-(none)}; return 0 ;; esac
  read -ra a <<<"${V[i]}"; n=${#a[@]}
  case "${K[i]}" in
    au.keep|au.allow)
      list_match_count "${K[i]}" "${V[i]}"; matched=$LM_COUNT; noun="active services"
      if [ "${K[i]}" = au.keep ] && [ "${V[i]}" = "$SERVICES_KEEP_DEFAULT" ]; then
        LS="the built-in list ($matched/${#a[@]} active services)"; return 0
      fi ;;
    ab.pkgs)
      list_match_count "${K[i]}" "${V[i]}"; matched=$LM_COUNT; noun="installed foreign packages" ;;
    ck.ignore) noun=entries ;;
  esac
  if [ "$noun" != entries ]; then
    if [ "$matched" = "?" ]; then LS="?/$n $noun: count unavailable"
    elif [ "$n" -eq 0 ]; then LS="0/0 $noun match: (none)"
    elif [ "$n" -gt "$max" ]; then LS="$matched/$n $noun match: ${a[*]:0:max} ${ELL:-…} (+$((n - max)) more, Enter = edit)"
    else LS="$matched/$n $noun match: ${a[*]}"
    fi
    return 0
  fi
  if [ "$n" -eq 0 ]; then LS="(none)"; return 0; fi
  if [ "$n" -gt "$max" ]; then
    LS="$n $noun: ${a[*]:0:max} ${ELL:-…} (+$((n - max)) more, Enter = edit)"
  else
    LS="$n $noun: ${a[*]}"
  fi
}

pane_lines() { # idx cols
  local i=$1 w=$(($2 - 4)) txt l n=0 first rd sg="" qhint="" room
  ELL="$R$YEL$B…$R"   # the one mark of cut text in the panel (the status line then offers "i")
  local maxd=5; [[ "${K[$1]}" = au.pacnew ]] && maxd=4
  PANE=("${B}${TI[i]}${R}")
  if is_split "$i"; then
    if [ "$COL" = 1 ]; then
      PANE[0]+="  ${CYN}${B}automatic${R}${DIM}  (what the background service answers; the Manual tab has its own value)${R}"
    else
      PANE[0]+="  ${CYN}${B}manual${R}${DIM}  (what aau answers when you run it; the Automatic tab has its own value)${R}"
    fi
  fi
  txt=${DE[i]}
  [ -n "$txt" ] || txt="No description yet. This question comes from the ${DOM[i]} translation file and is rarely seen. If you do not know what it does, leave it on \"ask\": then you decide every time it appears."
  wrap_to "$w" "$txt"
  for l in "${WL[@]:0:maxd}"; do PANE+=("  $l"); n=$((n + 1)); done
  [ "${#WL[@]}" -gt "$maxd" ] && PANE[maxd]="${PANE[maxd]} $ELL"
  while [ "$n" -lt "$maxd" ]; do PANE+=(""); n=$((n + 1)); done
  first=${IDS[i]%%;;*}
  recv "$i"; rd=$RV
  [ "${K[i]}" != au.keep ] || rd="the built-in list"
  on_service "$i" && sg="   Automatic: suggested ${SSUG[${K[i]}]-}"
  if [ "$first" != "aau setting" ]; then
    room=$((w - 22 - ${#rd} - ${#sg}))
    [ "$room" -lt 8 ] && room=8
    [ "${#first}" -gt "$room" ] && first="${first:0:$((room - 1))}$ELL$DIM"
    qhint="   Question: \"$first\""
  fi
  PANE+=("${DIM}  Recommended: ${rd}${sg}${qhint}${R}")
  PHINT=${#PANE[@]}   # first line of the key hints (the "i" popup shows them in full too)
  case "${K[i]}" in au.keep|au.allow) PANE[-1]="${DIM}  Service names, wildcards: docker*  user@*  ssh?  (\".service\" is optional)${R}" ;; esac
  if [[ ${K[i]} == hm.* ]]; then
    PANE+=("  ${GRN}${B}go${R} (G) continue   ${YEL}${B}warn${R} (V) continue + warning")
    if on_service "$i"; then
      PANE+=("  ${RED}${B}stop${R} (S) pause + notify (any hm report, not per repo)")
    else
      PANE+=("  ${YEL}${B}ask${R} (A) decide   ${RED}${B}stop${R} (S) do not start (any hm report, not per repo)")
    fi
  elif [ "${K[i]}" = au.newsfail ]; then
    PANE+=("  ${YEL}${B}warn${R} (V) continue + warning")
    PANE+=("  ${RED}${B}stop${R} (S) pause before the update + notify")
  elif [ "${K[i]}" = au.libs ]; then
    PANE+=("  ${RED}${B}no${R} (N) off   ${YEL}${B}warn${R} (V) report, go on")
    PANE+=("  ${RED}${B}stop${R} (S) hold the update (service: notify, manual: ask)")
  elif [ "${K[i]}" = nt.hook ]; then
    PANE+=("  ${GRN}${B}fallback${R} desktop, else the hook   ${CYN}${B}both${R} desktop and hook")
    PANE+=("  ${YEL}${B}only${R} the hook alone   ${BLU}${B}off${R} never the hook")
  elif [ "${K[i]}" = pr.noreview ]; then
    PANE+=("  ${GRN}${B}no${R} you read the build files and accept them (manual runs only; Ctrl-] = back)")
    PANE+=("  ${RED}${B}yes${R} no review: paru builds what the AUR has now")
  elif [ "${K[i]}" = ab.source ]; then
    PANE+=("  ${GRN}${B}vaur${R} AI-reviewed copy of the AUR   ${RED}${B}aur${R} the AUR itself")
    PANE+=("")
  elif [ "${K[i]}" = ab.prio ]; then
    PANE+=("  ${B}idle${R} spare time only   ${B}low${R} a small share   ${B}normal${R} not lowered")
    PANE+=("")
  elif [ "${K[i]}" = nt.level ]; then
    PANE+=("  ${B}alert${R} problems only   ${B}on${R} also results   ${B}all${R} also when idle")
    PANE+=("")
  elif [ "${T[i]}" = opt ]; then
    PANE+=("  ${GRN}${B}yes${R} on   ${RED}${B}no${R} off")
    PANE+=("")
  elif [ "${T[i]}" = text ]; then
    list_summary "$i"; PANE+=("  Current: $LS")
  elif [ "${T[i]}" = list ]; then
    if [ "${K[i]}" = au.news ] && on_service "$i"; then PANE+=("  ${YEL}${B}stop${R} stops and notifies you   ${YEL}${B}warn${R} (V) goes on, warns you   ${BLU}${B}skip${R} goes on, log only"); elif on_service "$i"; then PANE+=("  ${YEL}${B}stop${R} the service stops and notifies you   ${BLU}${B}skip${R} the service presses Enter (nothing chosen)"); else PANE+=("  ${YEL}${B}ask${R} you choose   ${BLU}${B}skip${R} aau presses Enter (you choose nothing)"); fi
    if [ "${K[i]}" = au.services ]; then PANE+=("  ${RED}${B}all${R} restart every service (also display manager, network)   ${CYN}${B}smart${R} (M) uses the lists in General"); else PANE+=(""); fi
  else
    if [ "${K[i]}" = au.update ]; then PANE+=("  ${GRN}${B}yes${R} goes on at once   ${YEL}${B}ask${R} you confirm (manual runs only; the service always goes on)"); elif [ "${K[i]}" = au.reboot ] && on_service "$i"; then PANE+=("  ${YEL}${B}warn${R} (V) the service only notifies you   ${RED}${B}yes${R} restarts by itself: buttons Restart now / Postpone / Cancel, then 60 s"); elif [ "${K[i]}" = pm.install ] && on_service "$i"; then PANE+=("  ${GRN}${B}yes${R} installs without asking   ${YEL}${B}stop${R} the service stops before the install and notifies you (you answer in aau)"); elif [ "${K[i]}" = au.pacnew ] && on_service "$i"; then PANE+=("  ${YEL}${B}stop${R} the service stops and notifies you (pacdiff needs you)   ${CYN}${B}notify${R} (T) skips them, you are only reminded   ${RED}${B}no${R} skips them silently"); elif [ "${K[i]}" = au.orphans ] && on_service "$i"; then PANE+=("  ${GRN}${B}yes${R} removes them   ${CYN}${B}notify${R} (T) leaves them, you are reminded   ${RED}${B}no${R} leaves them silently"); elif on_service "$i"; then PANE+=("  ${GRN}${B}yes${R} answers yes   ${RED}${B}no${R} answers no   ${YEL}${B}stop${R} the service stops and notifies you (you answer in aau)"); else PANE+=("  ${GRN}${B}yes${R} answers yes   ${RED}${B}no${R} answers no   ${YEL}${B}ask${R} you type the answer"); fi
    PANE+=("")
  fi
  if [ "${K[i]}" = au.pacnew ] && [ "$COL" != 1 ]; then PANE[6]="  ${YEL}${B}ask${R} you type the answer (y + Enter), then you keep the keyboard"; PANE[7]="  ${RED}${B}no${R} answers no: the files stay for later"; PANE[8]="  Ctrl-] = back to automatic mode"; fi
}

declare -A KLC=()
# line 1 depends on the row: only the keys that work for it, with full names. Line 2 is fixed.
build_keylines() { # [idx]
  local i=${1:-} key o k out="" k0 k1 k2 k3 k4 k5
  [ -n "$KL2" ] || { ky_v k0 'F /'; ky_v k1 '. ,'; ky_v k2 I; ky_v k3 '?'; ky_v k4 '!'; KL2=" ${k0} ${DIM}find${R}    ${k1} ${DIM}match${R}      ${k2} ${DIM}full text${R}    ${k3} ${DIM}panel${R}     ${k4} ${DIM}risks only${R}"; }
  [ -n "$KL3" ] || { ky_v k0 'Q/Esc'; ky_v k1 W; ky_v k2 X; ky_v k3 C; ky_v k4 U; ky_v k5 Z; KL3=" ${k0} ${DIM}quit${R}    ${k1} ${DIM}save${R}    ${k2} ${DIM}save & quit${R}    ${k3} ${DIM}compare${R}    ${k4} ${DIM}undo${R}    ${k5} ${DIM}all defaults${R}"; }
  key="$i|${COL:-0}"
  if [ -n "${KLC[$key]+x}" ]; then KL1=${KLC[$key]}; return 0; fi
  if [ -z "$i" ]; then
    ky_v k0 '↑ ↓'; ky_v k1 '← →'; ky_v k2 D
    KL1=" ${k0} ${DIM}move${R}    ${k1} ${DIM}change${R}    ${k2} ${DIM}default${R}"
  elif [ "${T[i]}" = text ]; then
    if [ "${K[i]}" = svc.every ]; then
      ky_v k0 '↑ ↓'; ky_v k1 '← →'; ky_v k2 Enter; ky_v k3 D
      KL1=" ${k0} ${DIM}move${R}    ${k1} ${DIM}common values${R}    ${k2} ${DIM}type any${R}    ${k3} ${DIM}default${R}"
    elif stepped_key "${K[i]}"; then
      ky_v k0 '↑ ↓'; ky_v k1 '← →'; ky_v k2 Enter; ky_v k3 D
      KL1=" ${k0} ${DIM}move${R}    ${k1} ${DIM}change${R}    ${k2} ${DIM}type${R}    ${k3} ${DIM}default${R}"
    else
      ky_v k0 '↑ ↓'; ky_v k1 Enter; ky_v k2 D
      KL1=" ${k0} ${DIM}move${R}    ${k1} ${DIM}edit${R}    ${k2} ${DIM}default${R}"
    fi
  else
    opts_arr "$i"
    for o in "${OPT[@]}"; do
      case "$o" in
        yes) k=Y ;; no) k=N ;; ask) k=A ;; skip) k=E ;; all) k=L ;;
        go) k=G ;; warn) k=V ;; smart) k=M ;; stop) k=S ;; notify) k=T ;; *) continue ;;
      esac
      ky_v k0 "$k"
      out+="${out:+    }${k0} ${DIM}$o${R}"
    done
    ky_v k0 '↑ ↓'; ky_v k1 '← →'; ky_v k2 D
    KL1=" ${k0} ${DIM}move${R}    ${k1} ${DIM}change${R}     ${DIM}set:${R}  $out    ${k2} ${DIM}default${R}"
  fi
  if [ -n "$i" ]; then   # what "D" sets, right after its name
    recv "$i"
    case "${K[i]}" in au.keep) RV="built-in list" ;; esac
    KL1+="  ${DIM}(${RV:-empty})${R}"
  fi
  KLC[$key]=$KL1
}

# panel_tail: the 4 risk lines of pane_risk (PANE[-4..-1]) -> 3 lines; nothing about risk when there is none
# (the "i" popup still shows everything). A warning goes before the note; a note with no room is marked "…".
panel_tail() {
  local n=$((${#PANE[@]} - 4)) l
  local -a tail=()
  [ "$RVMAX" -eq 0 ] || tail+=("${PANE[n]}")
  [ "$PLVL" -eq 0 ] || tail+=("${PANE[n + 1]}")
  for l in "${PANE[n + 3]}" "${PANE[n + 2]}"; do [ -z "$l" ] || tail+=("$l"); done
  [ "${#tail[@]}" -le 3 ] || tail[2]+=" $ELL"
  tail+=("" "" "")
  PANE=("${PANE[@]:0:n}" "${tail[@]:0:3}")
}

# layout: 6 header lines (title+tabs, 3 key lines, risk line, column titles) + list + rule + 12 pane lines + status = rows
render() {
  local vp nrows crow idx r tw line out maxw plain rest mk pv l dm pad warn cut=0
  if [ "$COMPACT" = 1 ] || [ "$ROWS" -lt 28 ]; then CPT=1; PANEH=4; else CPT=0; PANEH=12; fi
  vp=$((ROWS - 8 - PANEH)); [ "$vp" -lt 5 ] && vp=5
  LVP=$vp
  nrows=${#RTYPE[@]}
  crow=${ITEMROWS[CUR]}
  if [ "$TABID" = service ]; then COL=1; else COL=0; fi

  if [ "$crow" -lt "$TOP" ]; then
    TOP=$crow
    [ "$crow" -gt 0 ] && [ "${RTYPE[crow - 1]}" = h ] && TOP=$((crow - 1))
  fi
  [ "$crow" -ge $((TOP + vp)) ] && TOP=$((crow - vp + 1))
  [ "$TOP" -lt 0 ] && TOP=0

  maxw=$((COLS - 1))
  if [ "$ROWS" -lt 24 ] || [ "$COLS" -lt 50 ]; then
    printf '\e[H\e[J%s' "Terminal too small (need at least 50x24, now ${COLS}x${ROWS}). Enlarge it, or press Q."
    PY=0
    [ "${PROMPT:-0}" != 1 ] || printf '\r\n%s' "$ASK_TEXT ${ASK_WORDS[*]}"
    return
  fi
  if [ "$RULEW" != "$maxw" ]; then printf -v RULE '%*s' "$maxw" ''; RULE=${RULE// /─}; RULEW=$maxw; fi
  tw=$((COLS - 34)); [ "$tw" -lt 20 ] && tw=20

  tabbar
  build_keylines "${RREF[crow]}"
  line="${B}${CYN} AAU Config${R}  ${TB}"
  fit "$line" "$maxw"; out=$FIT$'\e[K\n'
  KDRAW=()
  for l in "$KL1" "$KL2" "$KL3"; do
    fit "$l" "$maxw"
    [[ $FIT != *…* ]] || fit "${l//    /  }" "$maxw"   # narrow terminal: narrower gaps, so no key is lost
    KDRAW+=("$FIT")
    if [[ ${HOVER-} == "k:$((${#KDRAW[@]} + 1)):"* ]]; then hl "$FIT" "${HOVER##*:}"; FIT=$HL; fi
    out+=$FIT$'\e[K\n'
  done
  if [ "$RHDR_OK" != 1 ]; then risk_header; RHDR_OK=1; fi
  fit "$RHDR" "$maxw"; out+=$FIT$'\e[K\n'
  plain="   answer      risk  ${TAB_HINT[$TABID]}"
  rest=$((maxw - ${#plain})); [ "$rest" -lt 0 ] && rest=0
  out+="${DIM}${plain}${RULE:0:rest}${R}"$'\e[K\n'

  for ((r = TOP; r < TOP + vp; r++)); do
    if [ "$r" -ge "$nrows" ]; then out+=$'\e[K\n'; continue; fi
    case "${RTYPE[r]}" in
      h) sec_title "${RREF[r]}"
         line="${B}${CYN}  ── ${ST} ──${R}"; fit "$line" "$maxw"; out+=$FIT$'\e[K\n' ;;
      i)
        idx=${RREF[r]}
        line=${TI[idx]:0:tw}
        pad=""; item_nested "$idx" && pad="   "
        item_idle "$idx"; dm=0; [ -z "$IDLE" ] || dm=1
        rowpill "$idx" "$dm"; pv=$PV
        colv "$idx"; recv "$idx"
        mk=" "; [ "$CV" != "$RV" ] && mk="${YEL}*${R}"
        risk_of "$idx" "$CV"; risk_set "$RISK"
        if [ "$r" = "$crow" ]; then
          line=" ${GRN}${B}▸${R} ${pad}${pv} ${mk} ${RBAR} ${REV} ${line} ${R}"
        else
          [ "$dm" = 0 ] || line="${DIM}${line}${R}"
          line="   ${pad}${pv} ${mk} ${RBAR}  ${line}"
        fi
        case "${K[idx]}" in
          au.keep|au.allow|ck.ignore)
            l="none (e.g. user@*.service)"; [ "${K[idx]}" != ck.ignore ] || l=none
            printf -v pad '%*s' $((26 - ${#TI[idx]})) ''
            [ "$r" = "$crow" ] || pad=" $pad"
            line+="${R}:${pad}${DIM}${V[idx]:-$l}${R}" ;;
          ab.pkgs)
            list_match_count "${K[idx]}" "${V[idx]}"
            if [ "$LM_COUNT" = "?" ]; then LM_NAMES="unavailable"
            elif [ -z "$LM_NAMES" ]; then LM_NAMES="none"
            fi
            pad=""; [ "$r" = "$crow" ] || pad=" "   # no value column here: the list follows its name
            line+="${R}:${pad}${DIM}${LM_NAMES}${R}" ;;
        esac
        if [ "${K[idx]}" = ck.scan ] && [ -n "$R" ] && ! command -v "${AURCK_SCAN_BIN:-aur-scan}" >/dev/null 2>&1; then
          plain "$line"; line=$'\e[90m'$PLAIN$R
        fi
        fit "$line" "$maxw"; out+=$FIT$'\e[K\n'
        ;;
    esac
  done

  out+="${DIM}${RULE}${R}"$'\e[K\n'
  pane_lines "${RREF[crow]}" "$COLS"
  while [ "${#PANE[@]}" -lt 9 ]; do PANE+=(""); done   # the risk lines start at the same row for every option
  pane_risk "${RREF[crow]}"
  if [ "$CPT" = 1 ]; then
    l=""; [ "$PLVL" -eq 0 ] || l=$RREASON
    warn=${PANE[-1]}
    if [ -n "$warn" ]; then [ -z "$l" ] || warn+=" $ELL"; l=$warn; fi
    [ "${#WL[@]}" -le 2 ] || PANE[2]+=" $ELL"
    PANE=("${PANE[0]}" "${PANE[1]}" "${PANE[2]}" "$l")
  else
    panel_tail
  fi
  for l in "${PANE[@]}"; do
    fit "$l" "$maxw" "$ELL"; out+=$FIT$'\e[K\n'
    [[ $FIT != *"$ELL"* ]] || cut=1
  done
  line="${DIM} $((CUR + 1))/${#ITEMROWS[@]}${R}"
  IROW=0
  # screen row of this status line: 6 header lines, the list, the rule, the panel. Never counted in $out:
  # ${out//[!$'\n']/} on a whole frame takes tens of milliseconds in a UTF-8 locale.
  local srow=$((6 + vp + 1 + ${#PANE[@]} + 1))
  if [ "$cut" != 0 ]; then
    plain "$line  $ELL "; clen "$PLAIN"; IFIRST=$((CLEN + 1)); ILAST=$((IFIRST + 10))
    IROW=$srow
    if [ "${HOVER-}" = i ]; then line+="  $ELL ${REV}${B}I full text${R}"
    else line+="  $ELL $(ky I) ${DIM}full text${R}"; fi
  fi
  [ "$DIRTY" = 1 ] && line+="  ${YEL}${B}[modified: ${NMOD}]${R}"
  [ -n "$SEARCH_Q" ] && line+="  ${CYN}${B}[find: ${SEARCH_Q}, ${#FOUND[@]}]${R}"
  [ "${RONLY:-0}" = 1 ] && line+="  ${CYN}${B}[risks only]${R}"
  if [ "${PROMPT:-0}" = 1 ]; then
    plain "$line"; clen "$PLAIN"; ask_spans $((CLEN + 3))
    PY=$srow
  fi
  [ -n "$MSG" ] && line+="  ${MSG}"
  fit "$line" "$maxw"; out+=$FIT$'\e[K'
  printf '\e[H%s\e[J' "$out"
}

# ====================================================================== input
# window size (one fork, only at start and on resize)
term_size() {
  local s
  s=$(stty size 2>/dev/null)
  ROWS=${s% *}; COLS=${s#* }
  [[ $ROWS =~ ^[0-9]+$ ]] || ROWS=24
  [[ $COLS =~ ^[0-9]+$ ]] || COLS=80
  LASTSIZE=$s
}

# press of the left or right button at column x, line y (both from 1): a tab is opened; an option is
# selected; a click on the selected one changes it (right button: backwards, left on a text: the editor).
# Positions come from what render() drew, never from the texts on the screen.
mouse_click() { # key: ESC [ < button ; x ; y M
  local s=${1#*<} b x y e a z t r p
  IFS=';' read -r b x y <<<"${s%M}"
  [[ $b =~ ^[02]$ && $x =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]] || return 0
  if [ "$y" = 1 ]; then
    for e in ${TABX[@]+"${TABX[@]}"}; do
      read -r a z t <<<"$e"
      if [ "$x" -ge "$a" ] && [ "$x" -le "$z" ]; then tab_set "$t"; return 0; fi
    done
    return 0
  fi
  # the list starts on line 7
  [ "$y" -ge 7 ] && [ "$y" -lt $((7 + ${LVP:-0})) ] || return 0
  r=$((TOP + y - 7))
  [ "$r" -lt "${#RTYPE[@]}" ] && [ "${RTYPE[r]}" = i ] || return 0
  for ((p = 0; p < ${#ITEMROWS[@]}; p++)); do
    [ "${ITEMROWS[p]}" = "$r" ] || continue
    if [ "$p" != "$CUR" ]; then CUR=$p
    elif [ "$b" = 2 ]; then cycle "${RREF[r]}" -1
    elif [ "${T[${RREF[r]}]}" = text ]; then tui_edit_text "${RREF[r]}"
    else cycle "${RREF[r]}" 1; fi
    return 0
  done
  return 0
}

# is more input waiting? (then the frame is not drawn: fast key repeat no longer lags behind)
key_pending() { read -t 0 2>/dev/null; }

read_key() {
  local s b x y
  while :; do
    read_raw "$@" || return 1
    [[ $KEY == $'\e[<'*M ]] || return 0
    s=${KEY#*<}
    IFS=';' read -r b x y <<<"${s%M}"
    [[ $b =~ ^[0-9]+$ ]] && [ $((b & 96)) = 32 ] || return 0
    [ "${HOVERABLE:-0}" = 1 ] || continue
    # also when a frame was skipped: it has to be drawn now
    if hover_update "$x" "$y" || [ "${SKIP:-0}" -gt 0 ]; then KEY=__hover; return 0; fi
  done
}
# a command key: an upper case letter does what the lower case one does (never called where text is typed)
fold_key() { [[ $KEY != [[:upper:]] ]] || KEY=${KEY,,}; }
read_raw() {
  local k r r2 rc cur idle=0 c
  KEY=""
  while :; do
    IFS= read -rsn1 -t "${1:-1}" k; rc=$?
    [ "$rc" -eq 0 ] && break
    [ "$rc" -gt 128 ] || return 1
    [ -z "${1:-}" ] || { KEY=__idle; return 0; }
    # idle or interrupted: the window size is read only after SIGWINCH, and now and then as a fallback
    idle=$((idle + 1))
    if [ "${TAKE_OK:-0}" = 1 ] && one_asked; then KEY=__take; return 0; fi
    if [ "$WINCHED" = 1 ] || [ $((idle % 5)) -eq 0 ]; then
      WINCHED=0
      cur=$(stty size 2>/dev/null)
      if [ "$cur" != "$LASTSIZE" ]; then term_size; KEY=__resize; return 0; fi
    fi
  done
  if [ "$k" = $'\e' ]; then
    r=""; IFS= read -rsn1 -t 0.05 r || true
    k+=$r
    if [ "$r" = "[" ] || [ "$r" = O ]; then
      # the whole sequence up to its final letter (arrows, Shift+arrows, mouse): nothing is left in the buffer
      c=0
      while [ "$c" -lt 20 ]; do
        IFS= read -rsn1 -t 0.05 r2 || break
        k+=$r2; c=$((c + 1))
        case "$r2" in [A-Za-z~]) break ;; esac
      done
    fi
  fi
  KEY=$k
}

# text options with a number (or interval) that left / right can change
stepped_key() {
  case "$1" in svc.bootdelay|au.keepn|ab.cooldown|nt.warnmax|nt.stale|nt.repeat|nt.remind|ab.minmem|ab.cpucore|ab.cputotal|ab.cpuwin|ab.retry|ab.timeout|up.minbat|ab.minbat) return 0 ;; esac
  return 1
}

REPEAT_STEPS=(1m 5m 10m 15m 30m 1h 2h 3h 4h 6h 8h 12h 1d 2d 3d 4d 5d 6d 7d 14d 30d)

# step_value KEY VALUE +1|-1 -> SV (no wrap-around)
step_value() {
  local k=$1 v=$2 d=$3 min=0 max=0 s=1 cur x sec
  SV=$v
  if [ "$k" = nt.repeat ] || [ "$k" = nt.remind ] || [ "$k" = nt.stale ] || [ "$k" = svc.bootdelay ]; then
    local -a steps=("${REPEAT_STEPS[@]}")
    [ "$k" = nt.repeat ] || [ "$k" = nt.remind ] || steps=(0 "${steps[@]}")
    [ "$k" != nt.remind ] || steps=(1d 3d 7d 14d 30d)
    [ "$k" != svc.bootdelay ] || steps=(0 1m 2m "${steps[@]:2}")
    cur=$(parse_interval "$v") || return 0
    for x in "${steps[@]}"; do
      sec=$(parse_interval "$x")
      if [ "$d" -gt 0 ]; then
        if [ "$sec" -gt "$cur" ]; then SV=$x; break; fi
      elif [ "$sec" -lt "$cur" ]; then SV=$x; fi
    done
    return 0
  fi
  case "$k" in
    au.keepn)    min=1; max=99 ;;
    nt.warnmax)  min=1; max=20 ;;
    ab.cooldown) max=999 ;;
    ab.minmem)   max=128 ;;
    ab.cpucore|ab.cputotal|up.minbat|ab.minbat) max=100; s=5 ;;
    ab.cpuwin)   min=1; max=60 ;;
    ab.retry)    min=1; max=999; s=5 ;;
    ab.timeout)  min=1; max=24 ;;
    *) return 0 ;;
  esac
  v=$((10#$v))
  if [ "$d" -gt 0 ]; then v=$(((v / s + 1) * s)); else v=$((((v - 1) / s) * s)); fi
  [ "$v" -ge "$min" ] || v=$min
  [ "$v" -le "$max" ] || v=$max
  SV=$v
}

cycle() { # idx direction
  if [ "${K[$1]}" = svc.every ]; then interval_cycle "$1" "$2"; return 0; fi
  if stepped_key "${K[$1]}"; then
    step_value "${K[$1]}" "${V[$1]}" "$2"
    if [ "$SV" != "${V[$1]}" ]; then V[$1]=$SV; DIRTY=1; CHG=1; fi
    return 0
  fi
  [ "${T[$1]}" = text ] && return 0
  local i=$1 d=$2 o=() n cur=0 j cv new
  if on_service "$i"; then read -ra o <<<"$(sopts_of "$i")"; else read -ra o <<<"$(opts_of "$i")"; fi
  cv=${V[i]}
  if on_service "$i"; then cv=${VS[i]:-${V[i]}}; fi
  n=${#o[@]}
  for ((j = 0; j < n; j++)); do [ "${o[j]}" = "$cv" ] && cur=$j; done
  new=${o[$(((cur + d + n) % n))]}; DIRTY=1; CHG=1
  if on_service "$i"; then VS[i]=$new; else V[i]=$new; fi
}

set_val() { # idx value
  [ "${T[$1]}" = text ] && return 0
  local o opts
  if on_service "$1"; then
    [ "$2" = ask ] && set -- "$1" stop
    opts=$(sopts_of "$1")
  else
    opts=$(opts_of "$1")
  fi
  for o in $opts; do
    if on_service "$1"; then
      [ "$o" = "$2" ] && { VS[$1]=$2; DIRTY=1; CHG=1; return; }
    else
      [ "$o" = "$2" ] && { V[$1]=$2; DIRTY=1; CHG=1; return; }
    fi
  done
  case "$2" in
    hold) MSG="${YEL}hold is not a value: pacnew = ask keeps the keyboard${R}" ;;
    skip) MSG="${YEL}skip is only for list questions (news, services, choices)${R}" ;;
    *)    MSG="${YEL}$2 is not available for this question${R}" ;;
  esac
}

tui_restore() { scr_leave; }

# rebuild the rows and stay on item $1 ("i<idx>") when it is still shown (else on the first one).
# "risks only" with nothing risky left on the tab is switched off again.
rebuild_cur() {
  local old=$1 n
  build_rows
  if [ "${#ITEMROWS[@]}" -eq 0 ]; then
    RONLY=0; build_rows; MSG="${DIM}no option carries risk${R}"
  fi
  CUR=0
  for ((n = 0; n < ${#ITEMROWS[@]}; n++)); do
    [ "${RTYPE[${ITEMROWS[n]}]}${RREF[${ITEMROWS[n]}]}" = "$old" ] && CUR=$n
  done
  TOP=0
}

# orphans = yes  ->  "Let pacman remove packages" = yes in the same column (otherwise pacman's second question stops the run)
sync_orphans() {
  local oi ri
  oi=${KIDX[au.orphans]:--1}; ri=${KIDX[pm.remove]:--1}
  [ "$oi" -ge 0 ] && [ "$ri" -ge 0 ] || return 0
  [ "${V[oi]}|${VS[oi]}" = "$1" ] && return 0
  if [ "${V[oi]}" = yes ] && [ "${V[ri]}" != yes ]; then
    V[ri]=yes; DIRTY=1; CHG=1
    MSG="${DIM}Let pacman remove packages set to yes in Manual (follows Remove packages nothing needs)${R}"
  fi
  if [ "${VS[oi]}" = yes ] && [ "${VS[ri]}" != yes ]; then
    VS[ri]=yes; DIRTY=1; CHG=1
    MSG="${DIM}Let pacman remove packages set to yes in Automatic (follows Remove packages nothing needs)${R}"
  fi
  return 0
}

# left/right on the interval: common values, no wrap-around (a custom value starts from 1h)
interval_cycle() {
  local i=$1 d=$2 j cur=2
  local -a p=(15m 30m 1h 2h 6h 12h 1d)
  for ((j = 0; j < ${#p[@]}; j++)); do [ "${p[j]}" = "${V[i]}" ] && cur=$j; done
  cur=$((cur + d))
  [ "$cur" -lt 0 ] && cur=0
  [ "$cur" -ge "${#p[@]}" ] && cur=$((${#p[@]} - 1))
  if [ "${V[i]}" != "${p[cur]}" ]; then V[i]=${p[cur]}; DIRTY=1; CHG=1; fi
}

# ====================================================================== one window (opt.oneconf)
# A new instance asks the old one to leave and takes over what was not saved yet. The old one looks at the request
# only while it waits in the menu itself: a dialog, the editor, the search line or a sudo prompt do not answer.
ONE_FD=""; ONE_PATH=""; ONE_OWNER=""; TAKE_OK=0; TAKE_WAIT=4; HAND_SAVED=0; HAND_CLASH=0

one_window_enabled() {
  local i
  if [ -n "${AAU_ONE_WINDOW:-}" ]; then [ "$AAU_ONE_WINDOW" != 0 ]; return; fi
  i=$(idx_of opt.oneconf); [ "$i" -lt 0 ] || [ "${V[i]}" != no ]
}

# ONE_SCOPE: the graphical session is one place; every console or SSH login is its own
one_scope() {
  local n
  if [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] && [ -z "${SSH_CONNECTION:-}" ]; then ONE_SCOPE=gui; return 0; fi
  n=${XDG_SESSION_ID:-}
  [ -n "$n" ] || n=$(tty 2>/dev/null) || n="tty"
  n=${n//[^a-zA-Z0-9_]/-}
  ONE_SCOPE=tty-${n#-}
}

# 0 = this instance is the one (or there is no way to tell); 1 = the old one is busy, ONE_OWNER = where it runs
STAGES=0   # 1 while the menu is starting on a terminal
stage() { [ "$STAGES" != 1 ] || printf '\r\033[K%s' "AAU Config: $1…"; }
stage_clear() { [ "$STAGES" != 1 ] || printf '\r\033[K'; }

one_claim() {
  local base=${XDG_RUNTIME_DIR:-$USER_STATE} fd end
  ONE_FD=""
  command -v flock >/dev/null 2>&1 || return 0
  one_scope
  ONE_PATH=$base/aau-config-$ONE_SCOPE.lock
  mkdir -p -- "$base" 2>/dev/null
  ( : >>"$ONE_PATH" ) 2>/dev/null || return 0
  exec {fd}>>"$ONE_PATH"
  if ! flock -n "$fd"; then
    stage "taking over the open window"
    : >"$ONE_PATH.take"
    end=$((SECONDS + TAKE_WAIT))
    until flock -n "$fd"; do
      if [ "$SECONDS" -ge "$end" ]; then
        rm -f -- "$ONE_PATH.take"
        ONE_OWNER=$(cat -- "$ONE_PATH" 2>/dev/null); ONE_OWNER=${ONE_OWNER:-another terminal}
        exec {fd}>&-
        return 1
      fi
      sleep 0.05
    done
  fi
  rm -f -- "$ONE_PATH.take"
  tty >"$ONE_PATH" 2>/dev/null
  ONE_FD=$fd
}

one_release() {
  [ -n "$ONE_FD" ] || return 0
  flock -u "$ONE_FD"   # also when a child process still holds the descriptor
  exec {ONE_FD}>&-
  ONE_FD=""
}

one_asked() {
  local t
  [ -n "$ONE_FD" ] && [ -e "$ONE_PATH.take" ] || return 1
  t=$(stat -c %Y -- "$ONE_PATH.take" 2>/dev/null) || return 1
  [ $((EPOCHSECONDS - t)) -le "$TAKE_WAIT" ]
}

# the values that differ from the snapshot (all of them with "1"): kind, key, value in the file, value here
handoff_dump() { # all(0|1)
  local i
  printf '@saved\t%s\n' "${SAVED:-0}"
  for ((i = 0; i < ${#K[@]}; i++)); do
    if [ "$1" = 1 ] || [ "${V[i]}" != "${SNAP_V[i]-}" ]; then
      printf 'v\t%s\t%s\t%s\n' "${K[i]}" "${SNAP_V[i]-}" "${V[i]}"
    fi
    if is_split "$i" && { [ "$1" = 1 ] || [ "${VS[i]-}" != "${SNAP_VS[i]-}" ]; }; then
      printf 's\t%s\t%s\t%s\n' "${K[i]}" "${SNAP_VS[i]-}" "${VS[i]-}"
    fi
  done
}

# puts a dump on top of the loaded values. HAND_CLASH: values that the file has changed too (ours win, unsaved)
handoff_apply() { # file
  local line kind key base val cur i s
  HAND_SAVED=0; HAND_CLASH=0
  while IFS= read -r line; do
    kind=${line%%$'\t'*}; line=${line#*$'\t'}
    if [ "$kind" = @saved ]; then HAND_SAVED=$line; continue; fi
    key=${line%%$'\t'*}; line=${line#*$'\t'}
    base=${line%%$'\t'*}; val=${line#*$'\t'}
    i=$(idx_of "$key"); [ "$i" -ge 0 ] || continue
    s=0; cur=${V[i]}
    if [ "$kind" = s ]; then is_split "$i" || continue; s=1; cur=${VS[i]-}; fi
    if [ "$key" = svc.enable ]; then case $val in yes|no) ;; *) continue ;; esac
    else cli_valid "$i" "$s" "$val" || continue; fi
    [ "$cur" = "$base" ] || [ "$cur" = "$val" ] || HAND_CLASH=$((HAND_CLASH + 1))
    if [ "$s" = 1 ]; then VS[i]=$val; else V[i]=$val; fi
  done <"$1"
}

# old instance: hand over and leave. It leaves only after the new one has read the changes (removed the file);
# 1 = nobody did, this instance stays as it was
one_handoff() {
  local all=0 state=$ONE_PATH.state n=0
  rm -f -- "$ONE_PATH.take"
  dirty_check
  if [ "$DIRTY" = 0 ] && [ "${SAVED:-0}" = 0 ]; then one_release; return 0; fi
  conf_exists || all=1
  ( umask 077; handoff_dump "$all" >"$state.tmp" ) && mv -f -- "$state.tmp" "$state" || return 1
  flock -u "$ONE_FD"
  while [ -e "$state" ]; do
    sleep 0.1; n=$((n + 1))
    if [ "$n" -ge 30 ] && flock -n "$ONE_FD"; then
      if [ -e "$state" ]; then rm -f -- "$state"; return 1; fi
      break
    fi
  done
  one_release
}

# new instance: take what the old one left
handoff_take() {
  HAND_SAVED=0; HAND_CLASH=0
  [ -n "$ONE_FD" ] && [ -f "$ONE_PATH.state" ] || return 1
  handoff_apply "$ONE_PATH.state"
  rm -f -- "$ONE_PATH.state"
}

# the file was saved by someone else since it was read: load it again and put our changes on top (not saved)
conf_merge() {
  local tmp
  if conf_exists && ! { conf_trusted && [ -r "$CONF" ]; }; then return 1; fi
  tmp=$(mktemp) || return 1
  handoff_dump 0 >"$tmp"
  K=(); S=(); L=(); D=(); T=(); DOM=(); IDS=(); TI=(); DE=(); V=(); VS=(); HAVE=(); SD=()
  load_catalog; collect_extras
  conf_stamp; CONF_STAMP=$CONF_NOW
  load_config; init_svc_item; snap_take
  handoff_apply "$tmp"
  rm -f -- "$tmp"
  dirty_check
}

# save from inside the menu: leave the alternate screen so the sudo prompt is readable
tui_save() {
  local rc
  SAVE_ERROR="could not save $CONF"
  scr_leave
  echo "Saving $CONF (sudo may ask for your password; the previous file stays as $CONF.bak)..."
  save_config; rc=$?
  if [ "$rc" = 3 ]; then
    if conf_merge; then
      SAVE_ERROR="file changed elsewhere: merged, check (C) and save again"
      [ "$HAND_CLASH" = 0 ] || SAVE_ERROR="file changed elsewhere: $HAND_CLASH of yours replace newer values, check (C)"
      CHG=1; oflags=   # dynamic scope: tui() rebuilds its rows
    else
      SAVE_ERROR="$CONF changed elsewhere and cannot be read safely: not saved"
    fi
  elif [ "$rc" = 0 ]; then
    [ -z "$CONF_STAMP" ] || { conf_stamp; CONF_STAMP=$CONF_NOW; }
    if sync_desktop_entries; then SAVE_ERROR=""
    else SAVE_ERROR="config saved, but desktop entries could not be updated"; rc=1
    fi
  fi
  [ "$rc" != 0 ] || review_offer
  scr_enter
  SKIP=0
  return $rc
}

# ====================================================================== text editor (framed box inside the menu)
# The edit buffer and the cursor (in characters) are globals, so the helpers can be tested.
EB=""; EP=0
edit_insert()    { EB=${EB:0:EP}$1${EB:EP}; EP=$((EP + ${#1})); }
edit_backspace() { [ "$EP" -gt 0 ] || return 0; EB=${EB:0:EP-1}${EB:EP}; EP=$((EP - 1)); }
edit_delete()    { [ "$EP" -lt "${#EB}" ] || return 0; EB=${EB:0:EP}${EB:EP+1}; }
edit_delword() {   # Ctrl-W: the word before the cursor
  local left=${EB:0:EP} t
  t=${left%"${left##*[![:space:]]}"}
  t=${t%"${t##*[[:space:]]}"}
  EB=$t${EB:EP}; EP=${#t}
}

# text_check IDX VALUE -> TERR: why VALUE (already cleaned) is not acceptable for the text option; empty = fine
TERR=""
text_check() {
  local v=$2
  TERR=""
  case "${K[$1]}" in
    svc.every)   valid_interval "$v" || TERR="invalid interval: e.g. 90s, 30m, 2h, 1d" ;;
    ab.cooldown) [[ $v =~ ^[0-9]{1,3}$ ]] || TERR="invalid: number of days (0-999)" ;;
    au.keepn)    [[ $v =~ ^[1-9][0-9]?$ ]] || TERR="invalid: number of versions (1-99)" ;;
    nt.warnmax)  [[ $v =~ ^([1-9]|1[0-9]|20)$ ]] || TERR="invalid: warning lines (1-20)" ;;
    svc.bootdelay) valid_stale "$v" || TERR="invalid: e.g. 5m, 1h (min 60s, 0 = off)" ;;
    nt.stale)    valid_stale "$v" || TERR="invalid: e.g. 12h, 3d (min 60s, 0 = off)" ;;
    nt.repeat|nt.remind) valid_interval "$v" || TERR="invalid: e.g. 1h, 6h, 1d (min 60s)" ;;
    ab.minmem)   valid_gb "$v" || TERR="invalid: gigabytes (0-128, 0 = off)" ;;
    ab.cpucore|ab.cputotal|up.minbat|ab.minbat) valid_pct "$v" || TERR="invalid: percent (0-100, 0 = off)" ;;
    ab.cpuwin)   valid_win "$v" || TERR="invalid: seconds (1-60)" ;;
    up.hours)    valid_hwin "$v" || TERR="invalid: from-to in full hours, e.g. 2-6 or 22-6 (0 = any time)" ;;
    ab.retry)    valid_retry "$v" || TERR="invalid: minutes (1-999)" ;;
    ab.timeout)  valid_hours "$v" || TERR="invalid: hours (1-24)" ;;
    au.keep)     [ -n "$v" ] || TERR="the list cannot be empty (D = built-in)" ;;
  esac
  return 0
}

# edit_pad TEXT WIDTH -> EPD: TEXT cut or padded to exactly WIDTH characters
edit_pad() {
  local s=${1:0:$2}
  printf -v EPD '%s%*s' "$s" $(($2 - ${#s})) ""
}

# draws the box over the lower part of the menu (the description panel). Uses the variables of
# tui_edit_text (dynamic scope): i, single, hint, err, voff (scrolling, updated here).
edit_draw() {
  local bw=$((COLS - 4)) iw nh fh nl h top row r ln seg t fill d out="" cl cc msg
  local -a hl=() ea=()
  FSPAN=()
  [ "$COLS" -ge 50 ] && [ "$ROWS" -ge 24 ] || return 0
  iw=$((bw - 4)); EDIT_W=$iw
  wrap_to "$iw" "$hint"; hl=("${WL[@]:0:4}"); nh=${#hl[@]}
  nl=$((${#EB} / iw + 1))
  if [ "$single" = 1 ]; then fh=1
  else fh=$nl; [ "$fh" -ge 3 ] || fh=3; [ "$fh" -le 6 ] || fh=6; fi
  h=$((nh + fh + 4)); top=$((ROWS - h))
  cl=$((EP / iw)); cc=$((EP % iw))
  [ "$cl" -ge "$voff" ] || voff=$cl
  [ "$cl" -lt $((voff + fh)) ] || voff=$((cl - fh + 1))
  [ "$voff" -le $((nl - fh)) ] || voff=$((nl - fh))
  [ "$voff" -ge 0 ] || voff=0

  t=${TI[i]:0:$((bw - 6))}; fill=$((bw - 5 - ${#t}))
  d=$(printf '%*s' "$fill" ""); d=${d// /─}
  row=$top
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}┌─ ${B}${t}${R}${CYN} ${d}┐${R}"
  for ((r = 0; r < nh; r++)); do
    row=$((row + 1)); edit_pad "${hl[r]}" "$iw"
    out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${DIM}${EPD}${R} ${CYN}│${R}"
  done
  for ((r = 0; r < fh; r++)); do
    row=$((row + 1)); ln=$((voff + r))
    seg=${EB:$((ln * iw)):iw}
    edit_pad "$seg" "$iw"
    out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${REV}${EPD}${R} ${CYN}│${R}"
  done
  row=$((row + 1))
  if [ -n "$err" ]; then
    edit_pad "$err" "$iw"; msg="${RED}${B}${EPD}${R}"
  elif [ "$single" = 1 ]; then
    edit_pad "" "$iw"; msg=$EPD
  else
    read -ra ea <<<"$EB"
    edit_pad "${#ea[@]} entries · line $((cl + 1))/$nl" "$iw"; msg="${DIM}${EPD}${R}"
  fi
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${msg} ${CYN}│${R}"
  row=$((row + 1))
  edit_foot "$row" "$iw" "Enter|save" "Esc|cancel" "Ctrl-U|clear" "Ctrl-W|del word" "←→ Home End|move"
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${FTXT} ${CYN}│${R}"
  d=$(printf '%*s' $((bw - 2)) ""); d=${d// /─}
  row=$((row + 1))
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}└${d}┘${R}"
  out+=$'\e['"$((top + 1 + nh + cl - voff))"';'"$((cc + 5))"'H'
  printf '%s' "$out"
}

# ---- list items: wide editor with a live preview of what the patterns match
PV_FOR=""; PV_TOP=0; PV_PAGE=1; PV_COUNT=0; PV_TOTAL=0; PV_NOHIT=""; EDIT_W=40
PV_RED=" "   # indices of the PVL lines that are drawn in red ("No match: ...!"), each followed by a space
declare -a PV_NAMES=() PV_ALL=() PVL=()
PV_NENT=0; PV_DIM=" "   # PV_NENT = entries of the list; PV_DIM = PVL lines drawn dim (like PV_RED, each index followed by a space)

preview_key() { case "$1" in au.keep|au.allow|ck.ignore) return 0 ;; esac; return 1; }

# preview_update KEY TEXT: matched names, their number, and the entries that match nothing
preview_update() {
  local key=$1 clean tok name hit
  local -a toks=() miss=()
  PV_FOR=$2; PV_TOP=0; PV_NAMES=(); PV_ALL=(); PV_NENT=0; PV_NOHIT=""
  clean=$(clean_list "$2" "$key")
  list_match_count "$key" '*'; PV_TOTAL=$LM_COUNT
  read -ra PV_ALL <<<"$LM_NAMES"
  list_match_count "$key" "$clean"; PV_COUNT=$LM_COUNT
  [ "$PV_COUNT" != '?' ] || return 0
  read -ra PV_NAMES <<<"$LM_NAMES"
  read -ra toks <<<"$clean"
  PV_NENT=${#toks[@]}
  for tok in "${toks[@]}"; do
    hit=0
    for name in "${PV_NAMES[@]}"; do
      case "$key" in
        au.*) svc_matches "$name" "$tok" && hit=1 ;;
        *)    list_matches_name "$name" "$tok" && hit=1 ;;
      esac
      [ "$hit" = 0 ] || break
    done
    [ "$hit" = 1 ] || miss+=("$tok")
  done
  PV_NOHIT="${miss[*]}"
}

# preview_lines KEY WIDTH HEIGHT STALE(0/1) -> PVL (plain text, at most HEIGHT lines)
preview_lines() {
  local key=$1 w=$2 h=$3 stale=$4 noun head m avail total r name k
  local -a doc=() sty=() miss=() mshort=() rest=()
  local -A is_m=()
  case "$key" in
    au.*)     noun="active services" ;;
    ck.ignore) noun="foreign packages" ;;
    *)        noun="entries" ;;
  esac
  PVL=(); PV_RED=" "; PV_DIM=" "
  if [ "$PV_TOTAL" = '?' ]; then PVL=("Preview unavailable: cannot list $noun"); return 0; fi
  read -ra miss <<<"$PV_NOHIT"
  m=$((PV_NENT - ${#miss[@]}))
  head="Matched: $m/$PV_NENT entries · $PV_COUNT of $PV_TOTAL $noun"
  # an ignore entry may name a chaotic-aur package too, so "x of y foreign" would not add up
  [ "$key" != ck.ignore ] || head="Matched: $m/$PV_NENT entries · $PV_TOTAL $noun"
  [ "$stale" = 0 ] || head+=" …"
  PVL+=("$head")
  # names are shown without ".service" (the list accepts both forms)
  for name in "${PV_NAMES[@]}"; do is_m[$name]=1; mshort+=("${name%.service}"); done
  for name in "${PV_ALL[@]}"; do [ -n "${is_m[$name]-}" ] || rest+=("${name%.service}"); done
  if [ "${#mshort[@]}" -gt 0 ]; then
    wrap_to "$w" "${mshort[*]}"
    for k in "${WL[@]}"; do doc+=("$k"); sty+=(n); done
  fi
  if [ "${#miss[@]}" -gt 0 ]; then
    if [ "${#doc[@]}" -gt 0 ]; then doc+=(""); sty+=(n); fi
    wrap_to "$w" "Not matched (${#miss[@]}): ${miss[*]}"
    for k in "${WL[@]}"; do doc+=("$k"); sty+=(r); done
  fi
  if [ "${#rest[@]}" -gt 0 ]; then
    if [ "${#doc[@]}" -gt 0 ]; then doc+=(""); sty+=(n); fi
    wrap_to "$w" "Other $noun (${#rest[@]}): ${rest[*]}"
    for k in "${WL[@]}"; do doc+=("$k"); sty+=(d); done
  fi
  total=${#doc[@]}
  avail=$((h - 1))
  [ "$avail" -ge 1 ] || return 0
  if [ "$total" -gt "$avail" ]; then avail=$((avail - 1)); [ "$avail" -ge 1 ] || avail=1; fi
  PV_PAGE=$avail
  [ "$PV_TOP" -le $((total - avail)) ] || PV_TOP=$((total - avail))
  [ "$PV_TOP" -ge 0 ] || PV_TOP=0
  for ((r = PV_TOP; r < total && r < PV_TOP + avail; r++)); do
    case "${sty[r]}" in r) PV_RED+="${#PVL[@]} " ;; d) PV_DIM+="${#PVL[@]} " ;; esac
    PVL+=("${doc[r]}")
  done
  [ "$total" -le "$avail" ] || PVL+=("PgUp/PgDn: lines $((PV_TOP + 1))-$((PV_TOP + avail)) of $total")
  return 0
}

# like edit_draw, but with the preview beside the field (below it on narrow terminals).
# Uses the variables of tui_edit_text (dynamic scope): i, hint, err, voff.
edit_draw_list() {
  local bw=$((COLS - 4)) iw lw rw side=0 nh body fh nl cl cc top row r ln t d out="" stale=0
  local -a hl=() ea=() left=()
  FSPAN=()
  [ "$COLS" -ge 50 ] && [ "$ROWS" -ge 24 ] || return 0
  iw=$((bw - 4))
  if [ "$COLS" -ge 80 ]; then side=1; lw=$((iw * 2 / 5)); rw=$((iw - lw - 3)); else lw=$iw; rw=$iw; fi
  EDIT_W=$lw
  wrap_to "$iw" "$hint"; hl=("${WL[@]:0:3}"); nh=${#hl[@]}
  body=$((ROWS - nh - 5)); [ "$body" -le 26 ] || body=26
  nl=$((${#EB} / lw + 1))
  fh=$nl; [ "$fh" -ge 3 ] || fh=3
  if [ "$side" = 1 ]; then [ "$fh" -lt "$body" ] || fh=$((body - 1))
  else [ "$fh" -le 5 ] || fh=5; fi
  cl=$((EP / lw)); cc=$((EP % lw))
  [ "$cl" -ge "$voff" ] || voff=$cl
  [ "$cl" -lt $((voff + fh)) ] || voff=$((cl - fh + 1))
  [ "$voff" -le $((nl - fh)) ] || voff=$((nl - fh))
  [ "$voff" -ge 0 ] || voff=0
  for ((r = 0; r < fh; r++)); do
    edit_pad "${EB:$(((voff + r) * lw)):lw}" "$lw"; left+=("${REV}${EPD}${R}")
  done
  if [ -n "$err" ]; then edit_pad "$err" "$lw"; left+=("${RED}${B}${EPD}${R}")
  else read -ra ea <<<"$EB"; edit_pad "${#ea[@]} entries · line $((cl + 1))/$nl" "$lw"; left+=("${DIM}${EPD}${R}"); fi
  [ "$EB" = "$PV_FOR" ] || stale=1
  if [ "$side" = 1 ]; then preview_lines "${K[i]}" "$rw" "$body" "$stale"
  else preview_lines "${K[i]}" "$rw" $((body - fh - 1)) "$stale"; fi

  top=$((ROWS - nh - body - 3))
  t=${TI[i]:0:$((bw - 6))}
  printf -v d '%*s' $((bw - 5 - ${#t})) ''; d=${d// /─}
  row=$top
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}┌─ ${B}${t}${R}${CYN} ${d}┐${R}"
  for ((r = 0; r < nh; r++)); do
    row=$((row + 1)); edit_pad "${hl[r]}" "$iw"
    out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${DIM}${EPD}${R} ${CYN}│${R}"
  done
  for ((r = 0; r < body; r++)); do
    row=$((row + 1))
    if [ "$side" = 1 ]; then
      ln=${left[r]-}
      [ -n "$ln" ] || printf -v ln '%*s' "$lw" ''
      edit_pad "${PVL[r]-}" "$rw"
      [[ $EPD != "PgUp/PgDn: "* ]] || { pv_keys "$row" $((lw + 8)); EPD=$FTXT${EPD:9}; }
      if [[ $PV_RED == *" $r "* ]]; then EPD="${RED}${B}${EPD}${R}"; elif [[ $PV_DIM == *" $r "* ]]; then EPD="${DIM}${EPD}${R}"; fi
      ln+=" ${CYN}│${R} $EPD"
    elif [ "$r" -le "$fh" ]; then ln=${left[r]}
    else
      edit_pad "${PVL[r - fh - 1]-}" "$iw"
      [[ $EPD != "PgUp/PgDn: "* ]] || { pv_keys "$row" 5; EPD=$FTXT${EPD:9}; }
      ln=$EPD
      if [[ $PV_RED == *" $((r - fh - 1)) "* ]]; then ln="${RED}${B}${EPD}${R}"; elif [[ $PV_DIM == *" $((r - fh - 1)) "* ]]; then ln="${DIM}${EPD}${R}"; fi
    fi
    out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${ln} ${CYN}│${R}"
  done
  row=$((row + 1))
  edit_foot "$row" "$iw" "Enter|save" "Esc|cancel" "Ctrl-U|clear" "Ctrl-W|del word" "PgUp PgDn|preview" "←→ Home End|move"
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}│${R} ${FTXT} ${CYN}│${R}"
  printf -v d '%*s' $((bw - 2)) ""; d=${d// /─}
  row=$((row + 1))
  out+=$'\e['"$row"$';1H\e[2K  '"${CYN}└${d}┘${R}"
  out+=$'\e['"$((top + 1 + nh + cl - voff))"';'"$((cc + 5))"'H'
  printf '%s' "$out"
}

# ---- the checks that a package skips (ck.ignore). The value stays "name[:atoll,vaur,scan] ..."
# mask bits: 1 = atoll, 2 = vaur, 4 = scan. Indexed arrays: an entry may be a glob ("*").
declare -a SK_N=() SK_M=()

skip_find() { # name -> SKI (-1 = no entry)
  for ((SKI = 0; SKI < ${#SK_N[@]}; SKI++)); do [ "${SK_N[SKI]}" != "$1" ] || return 0; done
  SKI=-1
}
skip_add() { # entry: entries of one name add up
  local n=$1 m=7 re='^(.*):((atoll|vaur|scan)(,(atoll|vaur|scan))*)$' c
  if [[ $n =~ $re ]]; then
    n=${BASH_REMATCH[1]}; c=${BASH_REMATCH[2]}; m=0
    [[ $c != *atoll* ]] || m=$((m | 1))
    [[ $c != *vaur* ]] || m=$((m | 2))
    [[ $c != *scan* ]] || m=$((m | 4))
  fi
  skip_find "$n"
  if [ "$SKI" -ge 0 ]; then SK_M[SKI]=$((SK_M[SKI] | m)); else SKI=${#SK_N[@]}; SK_N+=("$n"); SK_M+=("$m"); fi
}
skip_parse() { # value
  local t; local -a a=()
  SK_N=(); SK_M=()
  read -ra a <<<"$1"
  for t in ${a[@]+"${a[@]}"}; do skip_add "$t"; done
}
skip_value() { # -> SKV; an entry with nothing checked is dropped
  local k m c
  SKV=""
  for ((k = 0; k < ${#SK_N[@]}; k++)); do
    m=${SK_M[k]}; c=""
    [ "$m" -ne 0 ] || continue
    if [ "$m" -ne 7 ]; then
      (( !(m & 1) )) || c=atoll
      (( !(m & 2) )) || c+=${c:+,}vaur
      (( !(m & 4) )) || c+=${c:+,}scan
      c=:$c
    fi
    SKV+=${SKV:+ }${SK_N[k]}$c
  done
}
skip_is_glob() { [[ $1 == *[\*\?\[]* ]]; }
skip_cover() { # name -> SKC: what the patterns already skip for it
  local k
  SKC=0
  for ((k = 0; k < ${#SK_N[@]}; k++)); do
    skip_is_glob "${SK_N[k]}" || continue
    [[ $1 == ${SK_N[k]} ]] && SKC=$((SKC | SK_M[k]))   # glob intentionally unquoted
  done
  return 0
}

# ---- "Packages": one table for ab.pkgs (BUILD, MODE) and ck.ignore (a check that runs or is skipped).
# Arrows only move between cells; Space changes the cell under the cursor.
tui_pkgs() {
  local i=$1 ci=${KIDX[ck.ignore]} n t k d j m b x y s cx key bit title kind cur=0 col=0 top=0 vh wn iw line mark cell note="" redraw=1
  local orig skorig new hidden="" all=0 ncol=0 ncell adding=0 edit=0 buf="" can todo p avail used total state nw rowstate=""
  local auto_group check_group check_group_width check_group_pad
  local lpc=${AAU_LOCAL_CONF:-/etc/aau/local-packages} aau=${AAU_BIN:-aau} out
  local -a a=() rn=() box=() rowof=() first=() bits=() heads=() dl=() pats=()
  local -A on=() md=() inst=() cha=() hist=() ldir=() need=()

  for key in ck.atoll:1:ATOLL ck.vaur:2:VAUR ck.scan:4:SCAN; do
    IFS=: read -r key bit title <<<"$key"
    abv "$key"
    [ "$AV" != no ] || continue
    bits+=("$bit"); heads+=("$title"); all=$((all | bit))
  done
  ncol=${#bits[@]}; ncell=$((2 + ncol))

  list_match_cache_reset
  load_foreign_package_names
  if [ "$FOREIGN_PACKAGE_QUERY" != ok ]; then MSG="${RED}cannot list the installed packages (pacman -Qmq)${R}"; return 0; fi
  for n in ${FOREIGN_PACKAGE_NAMES[@]+"${FOREIGN_PACKAGE_NAMES[@]}"}; do inst[$n]=1; done
  abv ck.chaotic
  if [ "$AV" != no ]; then
    while IFS= read -r n; do [ -z "$n" ] || [ -n "${inst[$n]-}" ] || cha[$n]=1; done < <(chaotic_installed_names)
  fi
  unset 'cha[aau]' 'cha[chaotic-mirrorlist]'   # never checked anyway
  # packages the service saw as built on this machine (the first record of a name counts)
  while read -r kind n _; do
    [ -n "$n" ] && [ -z "${hist[$n]-}" ] && hist[$n]=$kind
  done < <(cat -- "${AAU_AUR_SEEN:-/var/lib/aau-aur-seen}" 2>/dev/null)
  hist[aau]=${hist[aau]:-local}   # aurck skips the updater, so there may be no history
  # "aau local": the folders with the PKGBUILD of local packages (lines: NAME DIRECTORY)
  pkgs_dirs() {
    local p dir
    ldir=()
    while read -r p dir; do
      [[ -z $p || $p == \#* || -z $dir ]] || ldir[$p]=$dir
    done < <(cat -- "$lpc" 2>/dev/null)
    need=()
    ABLC=()   # the risk of a package depends on whether it has a folder
    RHDR_OK=0
  }
  pkgs_dirs
  read -ra a <<<"${V[i]}"
  for t in ${a[@]+"${a[@]}"}; do
    n=${t%%:*}
    ab_mode_in "$n" "${V[i]}" || continue
    on[$n]=1; md[$n]=$AM
  done
  skip_parse "${V[ci]}"
  # installed packages first (AUR and local, chaotic among them), then checked names that are not installed
  local -A seen=()
  for n in "${!inst[@]}" "${!cha[@]}"; do [ -z "$n" ] || seen[$n]=1; done
  if [ "${#seen[@]}" -gt 0 ]; then mapfile -t rn < <(printf '%s\n' "${!seen[@]}" | LC_ALL=C sort); fi
  if [ "${#on[@]}" -gt 0 ]; then
    while IFS= read -r n; do [ -n "${seen[$n]-}" ] || { rn+=("$n"); seen[$n]=1; }; done < <(printf '%s\n' "${!on[@]}" | LC_ALL=C sort)
  fi
  local npk=${#rn[@]}   # the rows below are patterns and names that are only in the skip list
  for ((k = 0; k < ${#SK_N[@]}; k++)); do
    [ -n "${seen["${SK_N[k]}"]-}" ] || pats+=("${SK_N[k]}")
  done
  pkgs_value() {   # -> PKV
    local q p
    PKV=""
    for ((q = 0; q < npk; q++)); do
      p=${rn[q]}
      [ -n "${on[$p]-}" ] || continue
      PKV+=${PKV:+ }$p
      [ "${md[$p]}" = normal ] || PKV+=:${md[$p]}
    done
  }
  pkgs_value; orig=$PKV
  skip_value; skorig=$SKV

  # is_local NAME: not from the AUR; can_build NAME; applies NAME BIT: does this check look at the package at all?
  is_local() { [ "${hist[$1]-}" != aur ] && { [ -n "${ldir[$1]-}" ] || [ "${hist[$1]-}" = local ]; }; }
  can_build() { [ -z "${cha[$1]-}" ] && ! skip_is_glob "$1" && { [ -n "${inst[$1]-}" ] || [ -n "${on[$1]-}" ]; }; }
  applies() {
    [ "$1" != aau ] || return 1
    is_local "$1" || return 0
    [ "$2" = 4 ] && [ -n "${ldir[$1]-}" ]
  }
  # cell_put PLAIN WIDTH SELECTED [SHOWN]: centred, reversed under the cursor. PLAIN is ASCII of the width that
  # SHOWN takes on the screen: in the C locale ${#} counts the bytes of a mark, not its column
  cell_put() {
    local plain=$1 shown=${4:-$1} l r
    l=$((($2 - ${#plain}) / 2)); r=$(($2 - ${#plain} - l))
    [ "$3" != 1 ] || shown="${REV}${shown}${R}"
    printf -v line '%s%*s%s%*s' "$line" "$l" '' "$shown" "$r" ''
  }

  SKIP=0; HOVER=""
  while :; do
    rn=("${rn[@]:0:npk}")
    [ "${#pats[@]}" -eq 0 ] || rn+=("${pats[@]}")
    wn=14
    for n in ${rn[@]+"${rn[@]}"}; do [ "${#n}" -le "$wn" ] || wn=${#n}; done
    [ "$wn" -le $((COLS - 36 - 6 * ncol)) ] || wn=$((COLS - 36 - 6 * ncol))
    [ "$wn" -ge 10 ] || wn=10
    total=$((wn + 30 + 6 * ncol))   # name, FROM, BUILD, MODE and the checks
    iw=$((total + 24)); [ "$iw" -le $((COLS - 6)) ] || iw=$((COLS - 6))
    nw=$((iw - total - 2))          # the NOTE column, only when there is room for it
    [ "$cur" -lt "${#rn[@]}" ] || cur=$((${#rn[@]} - 1))
    [ "$cur" -ge 0 ] || cur=0
    hidden=""
    for ((k = 0; k < ${#SK_N[@]}; k++)); do
      (( SK_M[k] == 0 || (SK_M[k] & all) != 0 )) || hidden+=" ${SK_N[k]}"
    done
    # lines of the list: a package with a folder takes two, the folder is below its name
    avail=$((ROWS - 8 - 2 * edit)); [ -z "$hidden" ] || avail=$((avail - 1))
    [ "$avail" -ge 3 ] || avail=3
    dl=(); for ((j = 0; j < ${#rn[@]}; j++)); do [ "$j" != "$npk" ] || dl+=(-1); dl+=("$j"); done
    d=0
    for k in ${dl[@]+"${dl[@]}"}; do d=$((d + 1)); [ "$k" = -1 ] || [ -z "${ldir[${rn[k]}]-}" ] || d=$((d + 1)); done
    [ "$d" -ge "$avail" ] || avail=$d
    # pkgs_lines FROM TO (rows) -> used
    pkgs_lines() {
      local q; used=0
      for ((q = $1; q <= $2; q++)); do
        used=$((used + 1)); [ -z "${ldir[${rn[q]}]-}" ] || used=$((used + 1))
        [ "$q" != "$npk" ] || used=$((used + 1))
      done
    }
    [ "$cur" -ge "$top" ] || top=$cur
    while [ "$top" -lt "$cur" ]; do pkgs_lines "$top" "$cur"; [ "$used" -gt "$avail" ] || break; top=$((top + 1)); done
    while [ "$top" -gt 0 ]; do pkgs_lines $((top - 1)) $((${#rn[@]} - 1)); [ "$used" -le "$avail" ] || break; top=$((top - 1)); done

    printf -v auto_group '%6sAUTO%8s' '' ''
    check_group_width=$((ncol * 6)); [ "$check_group_width" -ge 18 ] || check_group_width=18
    check_group_pad=$(((check_group_width - 18) / 2))
    printf -v check_group '%*sAUTO/MANUAL CHECK%*s' "$check_group_pad" '' "$((check_group_width - 18 - check_group_pad))" ''
    printf -v line '  %-*s  %-7s %s%s' "$wn" PACKAGE FROM "$auto_group" "$check_group"
    box=("${DIM}${line}${R}")
    printf -v line '  %-*s  %-7s' "$wn" "" ""
    line+=" "; cell_put BUILD 7 0
    line+=" "; cell_put MODE 10 0
    for s in ${heads[@]+"${heads[@]}"}; do line+=" "; cell_put "$s" 5 0; done
    [ "$nw" -lt 8 ] || line+="  NOTE"
    box+=("${DIM}${line}${R}")
    rowof=(); first=(); vh=0; todo=""; rowstate=""
    for ((j = top; j < ${#rn[@]}; j++)); do
      pkgs_lines "$j" "$j"
      [ $((${#rowof[@]} + used)) -le "$avail" ] || break
      vh=$((vh + 1))
      n=${rn[j]}; mark=" "; [ "$j" != "$cur" ] || mark="▸"
      if [ "$j" = "$npk" ]; then box+=("${DIM}  PATTERNS AND NOT INSTALLED${R}"); rowof+=("$j"); fi
      s=""; state=""
      if [ "$j" -ge "$npk" ]; then
        m=0; for ((k = 0; k < npk; k++)); do [[ ${rn[k]} != $n ]] || m=$((m + 1)); done
        t="($m)"
      elif [ -n "${cha[$n]-}" ]; then t=chaotic
      elif is_local "$n"; then t=local
      elif [ -n "${inst[$n]-}" ]; then t=aur
      else t=-; s="not installed"
      fi
      printf -v line '%-*s' "$wn" "${n:0:wn}"
      # Flag local recipes and unreviewed -git upstream sources.
      p=""
      if ! skip_is_glob "$n"; then
        if is_local "$n" || [[ -n ${ldir[$n]-} || $n == *-git ]]; then p=$RED
        elif [ "$t" = aur ]; then p=$BLU; fi
      fi
      if [ "$j" = "$cur" ]; then line="${GRN}${B}${mark}${R} ${B}${p}${line}${R}  "; else line="$mark ${p}${line}${R}  "; fi
      printf -v line '%s%-7s ' "$line" "$t"
      d=0; [ "$j" != "$cur" ] || d=1
      if can_build "$n"; then
        if [ -n "${on[$n]-}" ]; then cell_put "[x]" 7 $((d && col == 0)) "${GRN}${B}[x]${R}"
        else cell_put "[ ]" 7 $((d && col == 0)) "${DIM}[ ]${R}"; fi
      else cell_put . 7 $((d && col == 0)) "${DIM}·${R}"; fi
      line+=" "
      if [ -n "${on[$n]-}" ]; then
        case "${md[$n]}" in relaxed) t=$YEL ;; strict) t=$CYN ;; *) t=$GRN ;; esac
        cell_put "${md[$n]}" 10 $((d && col == 1)) "${t}${md[$n]}${R}"
      else cell_put . 10 $((d && col == 1)) "${DIM}·${R}"; fi
      skip_find "$n"; m=0; [ "$SKI" -lt 0 ] || m=${SK_M[SKI]}
      SKC=0; [ "$j" -ge "$npk" ] || skip_cover "$n"
      for ((b = 0; b < ncol; b++)); do
        bit=${bits[b]}; line+=" "
        if [ "$j" -lt "$npk" ] && ! applies "$n" "$bit"; then cell_put . 5 $((d && col == b + 2)) "${DIM}·${R}"
        elif (( SKC & bit )); then cell_put .. 5 $((d && col == b + 2)) "${DIM}—*${R}"
        elif (( m & bit )); then cell_put . 5 $((d && col == b + 2)) "${YEL}—${R}"
        else cell_put . 5 $((d && col == b + 2)) "${GRN}✔${R}"; fi
      done
      if [ "$j" -lt "$npk" ]; then
        case "$n" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) state="VCS: not built" ;; esac
        if [ -n "${on[$n]-}" ] && [ -n "${inst[$n]-}" ]; then
          # asked after the table is on the screen (below): it takes a moment for each package
          if [ -z "${need[$n:${md[$n]}]+x}" ]; then todo=${todo:-$n:${md[$n]}}; state="checking…"
          elif [ -n "${need[$n:${md[$n]}]}" ]; then state="needs review (after W)"; fi
        fi
        [ -n "${inst[$n]-}${cha[$n]-}" ] || state="not installed"
      fi
      [ "$j" != "$cur" ] || rowstate=$state
      [ "$nw" -lt 8 ] || [ -z "$state" ] || line+="  ${DIM}${state:0:nw}${R}"
      box+=("$line")
      first[${#rowof[@]}]=1; rowof+=("$j")
      if [ -n "${ldir[$n]-}" ]; then
        p=${ldir[$n]/#"$HOME"/\~}
        [ "${#p}" -le $((iw - 4)) ] || p=…${p: -$((iw - 5))}   # the end of a path says the most
        box+=("    ${DIM}$p${R}"); rowof+=("$j")
      fi
    done
    for ((j = ${#rowof[@]}; j < avail; j++)); do box+=(""); done
    [ "${#rn[@]}" -gt 0 ] || box+=("${DIM}  no packages: + adds a name or pattern${R}")
    # a folder can be set for an installed package that did not come from the AUR
    n=${rn[cur]-}; can=0
    [ -z "$n" ] || [ -z "${inst[$n]-}" ] || [ "${hist[$n]-}" = aur ] || can=1
    s=$buf; [ "${#s}" -le $((iw - 22)) ] || s=…${s: -$((iw - 23))}
    [ "$edit" = 0 ] || box+=("Folder with the PKGBUILD of ${B}$n${R}:" "> ${s}_")
    [ "$adding" = 0 ] || box+=("New name or pattern: ${s}_")
    s=$rowstate; [ "${#s}" -le $((iw - 2)) ] || s=${s:0:iw - 3}…
    box+=("${DIM}${s}${R}")
    if [ -n "$note" ]; then box+=("$note")
    elif [ "$edit" = 1 ]; then box+=("${DIM}saved at once (sudo), not with W · empty = forget the folder${R}")
    elif [ "$adding" = 1 ]; then box+=("${DIM}Enter: add (all its checks skipped) · Esc: back${R}")
    else box+=("${DIM}✔ checked · — skipped · —* by a pattern · · does not apply${R}"); fi

    [ "$redraw" = 0 ] || { INBOX=0; render; redraw=0; }
    INBOX=1
    if [ "$edit" = 1 ]; then
      foot="Enter: save · Tab: complete · Ctrl-U: clear · Esc: back"
      FKEYS=("Enter: save|enter" "Tab: complete|tab" "Ctrl-U: clear|ctrlu" "Esc: back|esc")
    else
      foot="Space: change · A: all checks · +: add · I: modes"
      FKEYS=("Space: change|space" "A: all checks|rowall" "+: add|add" "I: modes|i")
      [ "$can" = 0 ] || { foot+=" · S: folder"; FKEYS+=("S: folder|dir"); }
      foot+=" · Enter: save · Esc: cancel"; FKEYS+=("Enter: save|enter" "Esc: cancel|esc")
    fi
    if [ -n "$hidden" ]; then
      s="Kept for a check that is off:$hidden"
      [ "${#s}" -le $((iw - 2)) ] || s="${s:0:iw - 3}…"
      box+=("${YEL}${s}${R}")
    fi
    box_draw "Packages" "$foot" "$iw" "${box[@]}"
    # one package at a time, without the network, and a waiting key goes first
    if [ -n "$todo" ] && ! read -t 0; then
      review_state "${todo%:*}" "${todo##*:}"; need[$todo]=$RV
      continue
    fi
    HOVERABLE=1; read_key || { MSG="${DIM}cancelled${R}"; break; }
    HOVERABLE=0
    [ "$KEY" != __hover ] || continue
    foot_click "$KEY"
    note=""
    if [ "$KEY" = __resize ]; then redraw=1; continue; fi
    if [ "$edit" = 1 ]; then   # typing the folder: every letter is text
      case "$KEY" in
        ""|enter)
          if ! command -v "$aau" >/dev/null 2>&1; then note="${RED}aau is not installed: cannot save the folder${R}"; continue; fi
          if [ -z "$buf" ]; then
            [ -n "${ldir[$n]-}" ] || { edit=0; redraw=1; continue; }
            d=--local-remove
          else
            # checked first, so the menu stays on the screen when the folder cannot be used
            if ! out=$("$aau" --local-check "$n" "$buf" 2>&1 </dev/null); then
              out=${out##*$'\n'}; note="${RED}${out#aau: }${R}"; continue
            fi
            d=--local-add
          fi
          scr_leave
          out="${GRN}folder saved${R}"
          if [ "$d" = --local-add ]; then "$aau" "$d" "$n" "$buf" || out="${RED}the folder was not saved${R}"
          else out="${GRN}folder forgotten (the files stay)${R}"; "$aau" "$d" "$n" || out="${RED}the folder is still set${R}"; fi
          scr_enter; SKIP=0; pkgs_dirs; note=$out; edit=0; redraw=1 ;;
        $'\e'|esc) edit=0; redraw=1 ;;
        $'\x7f'|$'\b') buf=${buf%?} ;;
        $'\x15'|ctrlu) buf="" ;;
        $'\t'|tab) path_tab "$buf"; buf=$PT; note=${PTN:+${DIM}${PTN}${R}} ;;
        *) if [ "${#KEY}" -eq 1 ] && [[ $KEY != [[:cntrl:]] ]]; then buf+=$KEY; fi ;;
      esac
      continue
    fi
    if [ "$adding" = 1 ]; then
      case "$KEY" in
        ""|enter)
          s=$(clean_list "$buf" ck.ignore)
          if [ -z "$s" ] || [ "$s" != "$buf" ] || [[ $buf == *" "* ]]; then note="${RED}not a valid name or pattern${R}"; continue; fi
          if [[ $s =~ $CK_SUFFIX_RE ]]; then skip_add "$s"; s=${s%:*}
          elif [ "$all" -ne 0 ]; then
            skip_find "$s"
            if [ "$SKI" -lt 0 ]; then SK_N+=("$s"); SK_M+=("$all")
            elif [ "${SK_M[SKI]}" -eq 0 ]; then SK_M[SKI]=$all; fi
          fi
          # the cursor goes to the row of this name; a new one gets a row below the packages
          for ((k = 0; k < ${#rn[@]}; k++)); do [ "${rn[k]}" != "$s" ] || break; done
          [ "$k" -lt "${#rn[@]}" ] || pats+=("$s")
          cur=$k; adding=0; redraw=1 ;;
        $'\e'|esc) adding=0; redraw=1 ;;
        $'\x7f'|$'\b') buf=${buf%?} ;;
        $'\x15'|ctrlu) buf="" ;;
        *) if [ "${#KEY}" -eq 1 ] && [[ $KEY != [[:cntrl:]] ]] && [ "${#buf}" -lt 80 ]; then buf+=$KEY; fi ;;
      esac
      continue
    fi
    # the footer words and the keys they stand for
    case "$KEY" in space) KEY=" " ;; rowall) KEY=a ;; add) KEY=+ ;; enter) KEY="" ;; esc) KEY=$'\e' ;; dir) KEY=s ;; esac
    # a click on a cell selects and changes it
    if [[ $KEY == $'\e[<0;'*M ]]; then
      s=${KEY#*<}; IFS=';' read -r b x y <<<"${s%M}"
      KEY=__none; j=$((y - BOXY - 3)); cx=$((x - BOXX - 3 - wn - 12))   # 0 = the first column of BUILD
      if [ "$j" -ge 0 ] && [ "$j" -lt "${#rowof[@]}" ]; then
        cur=${rowof[j]}
        if [ -n "${first[j]-}" ] && [ "$cx" -ge 0 ]; then   # the folder line only selects
          if [ "$cx" -lt 8 ]; then col=0; KEY=" "
          elif [ "$cx" -lt 18 ]; then col=1; KEY=" "
          elif [ $(((cx - 18) / 6)) -lt "$ncol" ]; then col=$((2 + (cx - 18) / 6)); KEY=" "
          fi
        fi
      fi
    fi
    fold_key
    n=${rn[cur]-}
    case "$KEY" in
      "") pkgs_value; skip_value
          if [ "$PKV" != "$orig" ] || [ "$SKV" != "$skorig" ]; then
            [ "$PKV" = "$orig" ] || V[i]=$PKV
            [ "$SKV" = "$skorig" ] || V[ci]=$SKV
            DIRTY=1; CHG=1; MSG="${GRN}changed (W = write to $CONF)${R}"
          fi
          break ;;
      $'\e'|q) MSG="${DIM}cancelled${R}"; break ;;
      i) POPUP_OVER=1; tui_popup "Build modes" "$(ab_modes_text)"; POPUP_OVER=0
         redraw=1 ;;   # draw the menu and the table again, without the popup
      s) if [ "$can" = 1 ]; then edit=1; buf=${ldir[$n]:-\~/}; buf=${buf/#"$HOME"/\~}
         elif [ -n "$n" ]; then note="${YEL}a folder is only for an installed local package (not from the AUR)${R}"; fi ;;
      +) adding=1; buf="" ;;
      $'\e[A'|$'\e[<64;'*) cur=$((cur - 1)) ;;
      $'\e[B'|$'\e[<65;'*) cur=$((cur + 1)) ;;
      $'\e[D') [ "$col" -le 0 ] || col=$((col - 1)) ;;
      $'\e[C') [ "$col" -ge $((ncell - 1)) ] || col=$((col + 1)) ;;
      $'\e[5~') cur=$((cur - vh)) ;;
      $'\e[6~') cur=$((cur + vh)) ;;
      $'\e[H'|$'\e[1~') cur=0 ;;
      $'\e[F'|$'\e[4~') cur=${#rn[@]} ;;
      " "|a)
        [ -n "$n" ] || continue
        if [ "$KEY" = " " ] && [ "$col" = 0 ]; then
          can_build "$n" || { note="${YEL}only installed AUR and local packages are built${R}"; continue; }
          if [ -n "${on[$n]-}" ]; then unset 'on[$n]'; continue; fi
          case "$n" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) note="${YEL}only -git VCS packages are built${R}"; continue ;; esac
          if [ -n "${ldir[$n]-}" ] && [ "${hist[$n]-}" != aur ]; then
            on[$n]=1; md[$n]=strict
            note="${YEL}its source is not reviewed; W offers the review of the recipe${R}"; continue
          fi
          [ "${hist[$n]-}" != local ] || { note="${YEL}a local package: set its folder first (S)${R}"; continue; }
          on[$n]=1; [ -n "${md[$n]-}" ] || md[$n]=normal
        elif [ "$KEY" = " " ] && [ "$col" = 1 ]; then
          [ -n "${on[$n]-}" ] || { note="${YEL}check BUILD first${R}"; continue; }
          if [ -n "${ldir[$n]-}" ] && [ "${hist[$n]-}" != aur ]; then
            md[$n]=strict; note="${YEL}a local package is built in strict mode only${R}"; continue
          fi
          case "${md[$n]}" in relaxed) md[$n]=normal ;; normal) md[$n]=strict ;; *) md[$n]=relaxed ;; esac
          [ "${md[$n]}" != relaxed ] || note="${YEL}relaxed: no baseline comparison, no check of the built package${R}"
        else
          SKC=0; [ "$cur" -ge "$npk" ] || skip_cover "$n"
          d=0
          for ((b = 0; b < ncol; b++)); do
            [ "$KEY" = a ] || [ "$col" = $((b + 2)) ] || continue
            [ "$cur" -ge "$npk" ] || applies "$n" "${bits[b]}" || continue
            d=$((d | bits[b]))
          done
          [ "$d" -ne 0 ] || { note="${YEL}this check does not apply to the package${R}"; continue; }
          d=$((d & ~SKC))
          [ "$d" -ne 0 ] || { note="${YEL}set by a pattern: change it in the pattern row${R}"; continue; }
          skip_find "$n"
          [ "$SKI" -ge 0 ] || { SKI=${#SK_N[@]}; SK_N+=("$n"); SK_M+=(0); }
          if (( (SK_M[SKI] & d) == d )); then SK_M[SKI]=$((SK_M[SKI] & ~d)); else SK_M[SKI]=$((SK_M[SKI] | d)); fi
        fi ;;
    esac
  done
  unset -f pkgs_value pkgs_dirs pkgs_lines is_local can_build applies cell_put
  SKIP=0; INBOX=0; HOVERABLE=0; HOVER=""; FKEYS=(); FSPAN=()
  return 0
}

# ---- what of "Packages to build" waits for a review? Read as your user from the hints root leaves (ab_hint_put);
# aau --accept-aur --pending asks root's own record again, so a wrong guess costs one line of text only.
# -> RV = new | changed | "" ; $3 = online: also ask whether the AUR recipe of a strict package moved
review_bump() { # url hint -> 0 = the recipe there differs from the accepted one by a version bump at most
  local tmp old new rc=1
  old=$(sed -n 's/^r //p' "$2")
  [ -n "$old" ] && tmp=$(mktemp -d) || return 1
  # umask and no user git config: the files as the service sees them (their modes are part of the facts)
  if (umask 022; GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null timeout 30 git clone -q "$1" "$tmp/r") </dev/null >/dev/null 2>&1 &&
     new=$(timeout 30 python3 -I -c "$AB_RECIPE_PY" "$tmp/r" "" 2>/dev/null); then
    ! { ab_recipe_same "$old" "$new" || ab_recipe_bump "$old" "$new"; } || rc=0
  fi
  rm -rf -- "$tmp"
  return "$rc"
}
review_state() { # name mode [online]
  local n=$1 base dir="" key f want file url head
  local hints=${AAU_REVIEWED_DIR:-/var/lib/aau/reviewed} lpc=${AAU_LOCAL_CONF:-/etc/aau/local-packages} hist
  RV=""
  case "$n" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) return 0 ;; esac
  [ "$2" != relaxed ] || return 0
  hist=$(awk -v n="$n" '$2 == n { print $1; exit }' "${AAU_AUR_SEEN:-/var/lib/aau-aur-seen}" 2>/dev/null)
  [ "$hist" = aur ] || dir=$(awk -v n="$n" '$1 == n { sub(/^[^ ]+ +/, ""); print; exit }' "$lpc" 2>/dev/null)
  if [ -n "$dir" ]; then
    [ "$2" = strict ] || return 0
    key=.local-$n
  else
    [ "$hist" != local ] || return 0
    key=$(ab_base_of "$n")
  fi
  f=$hints/$key
  [ -f "$f" ] || { RV=new; return 0; }
  if [ "$2" = strict ] && ! grep -qxF 'strict yes' "$f"; then
    RV=new
    return 0
  fi
  if [ -n "$dir" ]; then
    [ "$(awk '$1 == "d" { print $2 }' "$f")" = "$(printf '%s' "$dir" | sha256sum | cut -d' ' -f1)" ] || { RV=changed; return 0; }
    while read -r _ file want; do
      [ "$file" = .SRCINFO ] || [ "$(sha256sum 2>/dev/null < "$dir/$file" | cut -d' ' -f1)" = "$want" ] || RV=changed
    done < <(grep '^p ' "$f")
  elif [ "$2" = strict ] && [ "${3:-}" = online ]; then
    url=https://vaur.butterfly.so
    [ -z "${KIDX[ab.source]-}" ] || [ "${V[KIDX[ab.source]]}" != aur ] || url=https://aur.archlinux.org
    url=${AAU_REVIEW_URL:-$url}
    head=$(GIT_TERMINAL_PROMPT=0 timeout 20 git ls-remote "$url/$key.git" HEAD </dev/null 2>/dev/null |
      awk '$2 == "HEAD" { print $1; exit }')
    [ -z "$head" ] || [ "$head" = "$(awk '$1 == "c" { print $2 }' "$f")" ] || review_bump "$url/$key.git" "$f" || RV=changed
  fi
  return 0
}

# after the config was saved (the menu is off the screen): offer the reviews that are due
review_offer() {
  local t n a aau=${AAU_BIN:-aau} list="" i
  local -a tok=() names=()
  local -A have=()
  i=${KIDX[ab.pkgs]-}
  [ -n "$i" ] && [ -t 0 ] && command -v "$aau" >/dev/null 2>&1 || return 0
  for t in aur.master ab.enable; do
    [ -z "${KIDX[$t]-}" ] || [ "${V[KIDX[$t]]}" = yes ] || return 0
  done
  read -ra tok <<<"${V[i]}"
  [ "${#tok[@]}" -gt 0 ] || return 0
  while read -r n; do [ -z "$n" ] || have[$n]=1; done < <(pacman -Qmq 2>/dev/null)
  echo "Checking which recipes need your review..."
  for t in "${tok[@]}"; do
    n=${t%%:*}
    [ -n "${have[$n]-}" ] && ab_mode_in "$n" "${V[i]}" || continue
    review_state "$n" "$AM" online
    [ -z "$RV" ] || { names+=("$n"); list+="${list:+, }$n ($RV)"; }
  done
  [ "${#names[@]}" -gt 0 ] || return 0
  printf 'To review: %s\n' "$list"
  read -r -p "Review them now (sudo)? [Y/n] " a || return 0
  case "$a" in ""|[yYtT]*) ;; *) echo "Later: aau --accept-aur PACKAGE, or key A in the AUR tab of aau-logs"; sleep 2; return 0 ;; esac
  # wait only when there is something to read: back to the menu at once when the reviews went through
  "$aau" --accept-aur --pending "${names[@]}" || read -r -p "Enter = back to aau-config " a || true
}

# path_tab TEXT: completes the folder name -> PT, PTN = the choices when there are several
path_tab() {
  local full=${1/#\~/$HOME} pre c n=0
  local -a m=()
  PT=$1; PTN=""
  mapfile -t m < <(compgen -d -- "$full")
  [ "${#m[@]}" -gt 0 ] || { PTN="no such folder"; return 0; }
  pre=${m[0]}
  for c in "${m[@]}"; do
    while [[ $c != "$pre"* ]]; do pre=${pre%?}; done
  done
  if [ "${#m[@]}" = 1 ]; then pre+=/
  else
    for c in "${m[@]}"; do PTN+="${c##*/}/  "; n=$((n + 1)); [ "$n" -lt 8 ] || { PTN+="…"; break; }; done
  fi
  PT=$pre
  [[ $1 != \~* ]] || PT=\~${pre#"$HOME"}
}

# the three modes of "Packages to build": shown by I in the table and in the full text of the option
ab_modes_text() {
  printf '%snormal%s (default, recommended)\n' "$GRN$B" "$R"
  printf '  Every AAU gate applies: the baseline (maintainer, source hosts, .install, SKIP), the checks after prepare(), the check of the built package, and aur-scanner if Security scan is on.\n\n'
  printf '%sstrict%s\n' "$CYN$B" "$R"
  printf '  Everything in normal, plus an exact comparison of the reviewed recipe files, including .SRCINFO. A plain version bump (literal pkgver/pkgrel and, with a new pkgver, its checksums) needs no review. Any other recipe change does, and so does every change of a local package: aau --accept-aur PACKAGE, or review and install the update manually with aau (that review record is valid for 2 days and used once). A strict record from an older version may need one more review. The upstream source code is not reviewed.\n\n'
  printf '%srelaxed%s\n' "$RED$B" "$R"
  printf '  No baseline comparison and no check of the built package. aur-scanner (if on), the cooldown, the version and integrity checks and the build isolation stay. Baselines are not updated: back in normal, a package may be refused until you have reviewed it.\n\n'
  printf 'Packages of one pkgbase are built together and use the strictest of their modes.\n'
  printf -- '-git packages: the upstream code is not reviewed in any mode.\n'
}

# edit a text item in a framed box (own mini editor; no readline, no history, no scrollback of the terminal)
tui_edit_text() {
  if [ "${K[$1]}" = ab.pkgs ]; then tui_pkgs "$1"; return 0; fi
  local i=$1 EB EP err="" hint new norm single=0 voff=0
  local -a a=()
  case "${K[i]}" in svc.every|svc.bootdelay|ab.cooldown|au.keepn|nt.warnmax|nt.stale|nt.repeat|nt.remind|ab.minmem|ab.cpucore|ab.cputotal|ab.cpuwin|ab.retry|ab.timeout|up.hours|up.minbat|ab.minbat) single=1 ;; esac
  case "${K[i]}" in
    svc.every)   hint='Interval: 90s, 30m, 2h, 1d (at least 60s).' ;;
    ab.timeout)  hint='Longest compile time of one package in an automatic build, in hours (1-24).' ;;
    ab.cooldown) hint='Days to wait after the newest AUR commit (0-999).' ;;
    au.keepn)    hint='Versions of every installed package kept in the cache (1-99).' ;;
    nt.warnmax)  hint='Maximum warning lines in a notification (1-20).' ;;
    svc.bootdelay) hint='Wait after boot before the first update: e.g. 5m, 1h (0 = no wait).' ;;
    nt.stale)    hint='Time without a successful service run before warning: e.g. 12h, 3d (0 = never).' ;;
    nt.remind)   hint='Reminder interval: e.g. 1d, 7d, 30d (at least 60s).' ;;
    nt.repeat)   hint='Repeat interval: e.g. 1h, 6h, 1d (at least 60s).' ;;
    ab.minmem)   hint='Free memory needed before a build starts, in GB (0-128, 0 = no check).' ;;
    ab.cpucore)  hint='A build waits when one core was at least this busy, in percent (0-100, 0 = ignore cores).' ;;
    ab.cputotal) hint='A build waits when the whole CPU was at least this busy, in percent (0-100, 0 = ignore).' ;;
    up.hours)    hint='Full hours the service may start in: e.g. 2-6 or 22-6 (0 = any time).' ;;
    up.minbat)   hint='On battery the service postpones an update below this charge, in percent (0-100, 0 = no limit).' ;;
    ab.minbat)   hint='On battery an automatic AUR build waits below this charge, in percent (0-100, 0 = no limit).' ;;
    ab.cpuwin)   hint='How long the CPU is measured before each package, in seconds (1-60).' ;;
    ab.retry)    hint='How often a postponed build is looked at again, in minutes (1-999).' ;;
    au.keep)     hint='Never restart these. Wildcards: docker* user@* ssh?' ;;
    au.allow)    hint='Always restart these. Wildcards: docker* user@*. Empty = none.' ;;
    *)           hint='Names separated by spaces, globs allowed (foo-git lib32-*). Empty = none.' ;;
  esac
  EB=${V[i]}; EP=${#EB}
  local draw=edit_draw
  if preview_key "${K[i]}"; then
    draw=edit_draw_list
    list_match_cache_reset   # services / packages may have changed since the menu was opened
    preview_update "${K[i]}" "$EB"
  fi
  printf '\e[?25h'
  SKIP=0; INBOX=1; HOVER=""; FSPAN=()
  while :; do
    # more keys waiting (a paste): do not draw this frame (at most 50 in a row)
    if [ "$SKIP" -lt 50 ] && key_pending; then SKIP=$((SKIP + 1)); else SKIP=0; "$draw"; fi
    # the preview is recomputed after a short pause in typing, so that typing stays smooth
    if [ "$draw" = edit_draw_list ] && [ "$EB" != "$PV_FOR" ]; then
      HOVERABLE=1; read_key 0.4 || { MSG="${DIM}cancelled${R}"; break; }
      HOVERABLE=0
      if [ "$KEY" = __idle ]; then preview_update "${K[i]}" "$EB"; SKIP=0; continue; fi
    else
      HOVERABLE=1; read_key || { MSG="${DIM}cancelled${R}"; break; }
      HOVERABLE=0
    fi
    [ "$KEY" != __hover ] || continue
    foot_click "$KEY"
    err=""
    case "$KEY" in
      "")
        new=$(clean_list "$EB" "${K[i]}")
        read -ra a <<<"$EB"; norm="${a[*]}"
        if [ "$new" != "$norm" ]; then
          EB=$new; EP=${#EB}; err="removed unsupported entries: Enter = ok"; continue
        fi
        text_check "$i" "$new"
        if [ -n "$TERR" ]; then err=$TERR; continue; fi
        if [ "$new" != "${V[i]}" ]; then
          V[i]=$new; DIRTY=1; CHG=1; MSG="${GRN}changed (W = write to $CONF)${R}"
        fi
        break ;;
      $'\e') MSG="${DIM}cancelled${R}"; break ;;
      __resize) render ;;
      $'\e[D') [ "$EP" -le 0 ] || EP=$((EP - 1)) ;;
      $'\e[C') [ "$EP" -ge "${#EB}" ] || EP=$((EP + 1)) ;;
      $'\e[H'|$'\e[1~'|$'\x01') EP=0 ;;
      $'\e[F'|$'\e[4~'|$'\x05') EP=${#EB} ;;
      $'\e[A') EP=$((EP > EDIT_W ? EP - EDIT_W : 0)) ;;
      $'\e[B') EP=$((EP + EDIT_W < ${#EB} ? EP + EDIT_W : ${#EB})) ;;
      $'\e[5~') PV_TOP=$((PV_TOP - PV_PAGE)) ;;
      $'\e[6~') PV_TOP=$((PV_TOP + PV_PAGE)) ;;
      $'\e[3~') edit_delete ;;
      $'\x7f'|$'\b') edit_backspace ;;
      $'\x15') EB=""; EP=0 ;;
      $'\x17') edit_delword ;;
      $'\e['*|$'\eO'*) ;;   # other escape sequences, also the mouse (the menu has it on)
      *) if [ "${#KEY}" -eq 1 ] && [[ $KEY != [[:cntrl:]] ]]; then
           if [ "${#EB}" -lt 4000 ]; then edit_insert "$KEY"; else err="limit of 4000 characters reached"; fi
         fi ;;
    esac
  done
  printf '\e[?25l'
  SKIP=0; INBOX=0; HOVERABLE=0; HOVER=""
  return 0
}

# every split question gets its own explicit service value (= the manual one until you change it);
# the menu item "Automatic updates" shows the real systemd state
init_svc_item() {
  local si j SN IX
  for ((j = 0; j < ${#K[@]}; j++)); do
    if is_split "$j"; then
      svc_default_v "${K[j]}" "${D[j]}"; SD[j]=$SN
      [ "${K[j]}" != au.pacnew ] || SD[j]=notify   # the service cannot merge: notify = skip and remind you, no = skip silently, stop = every round stops
      [ -z "${VS[j]}" ] && { svc_default_v "${K[j]}" "${V[j]}"; VS[j]=$SN; }
    fi
  done
  idx_v svc.enable; si=$IX; [ "$si" -ge 0 ] || return 0
  if [ -f "$AGENT_UNIT" ] && systemctl is-enabled --quiet aau-agent.service 2>/dev/null; then V[si]=yes; else V[si]=no; fi
}

# snapshot of the values when the menu opens: DIRTY means "differs from the snapshot", so a change that is
# undone again is not a modification
declare -a SNAP_V=() SNAP_VS=()
snap_take() { SNAP_V=("${V[@]}"); SNAP_VS=("${VS[@]}"); }
dirty_check() {
  local i
  DIRTY=0; NMOD=0
  for ((i = 0; i < ${#K[@]}; i++)); do
    [ "${V[i]}" = "${SNAP_V[i]-}" ] || NMOD=$((NMOD + 1))
    [ "${VS[i]-}" = "${SNAP_VS[i]-}" ] || NMOD=$((NMOD + 1))
  done
  [ "$NMOD" -eq 0 ] || DIRTY=1
  return 0
}

# returns 0 when saved, 1 when left without saving, 2 when there is no terminal,
# 3 when a new window took over, 4 when the old window was busy
tui() {
  if ! { [ -t 0 ] && [ -t 1 ]; }; then
    echo "aau --config needs a terminal" >&2; return 2
  fi
  setup_colors
  CUR=0; TOP=0; DIRTY=0; NMOD=0; CHG=0; MSG=""; RONLY=0; COL=0; RHDR_OK=0; RULEW=0; SKIP=0; WINCHED=0
  SAVED=0; SEARCH_Q=""; FOUND=(); FPOS=0; COMPACT=0; DETECTED=""
  TABID=general; TCUR=(); TTOP=()
  init_svc_item
  snap_take
  # first config: switch on what this machine uses; it counts as a change until it is saved
  if ! conf_exists; then detect_defaults; dirty_check; fi
  local moved=0 taken=0
  if one_window_enabled; then
    if ! one_claim; then
      stage_clear
      printf 'AAU Config is already open on %s and busy there (a dialog, the editor, the search line or sudo).\nFinish or close it there.\n' "$ONE_OWNER"
      read -rp "Enter closes this window "
      return 4
    fi
    if handoff_take; then taken=1; SAVED=$HAND_SAVED; dirty_check; fi
  fi
  build_keylines
  term_size
  set_flags; tabs_visible
  build_rows
  stage_clear
  scr_enter
  if [ "$F_AURM" = yes ] || [ "$F_AURS" = yes ]; then
    stage "checking installed AUR packages"
    load_foreign_package_names
  fi
  STAGES=0
  if [ -n "$CONF_INVALID" ]; then
    MSG="${YEL}invalid values, defaults shown (a save writes them): $CONF_INVALID${R}"
  elif [ -n "$CK_DROPPED" ]; then
    MSG="${YEL}invalid in 'Packages' (skipped checks; a save removes them): $CK_DROPPED${R}"
  elif [ "${#CONF_NEW[@]}" -gt 0 ]; then
    MSG="${YEL}${#CONF_NEW[@]} new option(s) since this file was written (defaults shown, W saves them)${R}"
  fi
  if [ "${#CONF_UNKNOWN[@]}" -gt 0 ] && [ -z "$CONF_INVALID" ]; then
    MSG="${YEL}${#CONF_UNKNOWN[@]} key(s) this aau does not know are dropped on save (kept in aau.conf.bak): ${CONF_UNKNOWN[*]}${R}"
  fi
  if [ -n "$DETECTED" ]; then
    MSG="${CYN}detected here and switched on: $DETECTED (W = save)${R}"
  fi
  if [ "$taken" = 1 ] && [ "$DIRTY" = 1 ]; then
    MSG="${CYN}moved here with $NMOD unsaved change(s) (C = show, W = save)${R}"
    [ "$HAND_CLASH" = 0 ] || MSG="${YEL}moved here: $HAND_CLASH change(s) replace newer values in the file (C = show)${R}"
  fi
  trap 'tui_restore; exit 130' INT TERM
  trap 'WINCHED=1' WINCH

  local idx n vp result=1 oldidx rk crow_ rv oi_ prev_orph oflags zask=0 asked
  while :; do
    # more keys waiting: do not draw this frame (at most 8 in a row)
    if [ "$SKIP" -lt 8 ] && key_pending; then SKIP=$((SKIP + 1)); else SKIP=0; render; fi
    HOVERABLE=1; TAKE_OK=1; read_key || break
    HOVERABLE=0; TAKE_OK=0
    [ "$KEY" != __hover ] || continue
    [[ $KEY != $'\e[<'*m ]] || continue   # a button release: the message of the click stays
    if [ "$KEY" = __take ]; then
      if one_handoff; then moved=1; break; fi
      MSG="${YEL}the other window did not take over: still here${R}"; SKIP=0
      continue
    fi
    # nothing is visible on a too small terminal: only leaving works, no value changes unseen
    if [ "$ROWS" -lt 24 ] || [ "$COLS" -lt 50 ]; then
      fold_key
      case "$KEY" in q|$'\e'|__resize) ;; *) continue ;; esac
    fi
    n=${#ITEMROWS[@]}
    crow_=${ITEMROWS[CUR]}; idx=${RREF[crow_]}; rk=i$idx
    vp=$((ROWS - 8 - PANEH)); [ "$vp" -lt 5 ] && vp=5
    MSG=""; CHG=0
    oi_=${KIDX[au.orphans]:--1}; prev_orph=; [ "$oi_" -ge 0 ] && prev_orph="${V[oi_]}|${VS[oi_]}"
    oflags=$F_AM$F_AURM$F_AURS$F_SVC$F_CHA$F_AB$F_HM$F_SM$F_NT
    key_click "$KEY"
    fold_key
    asked=$zask; zask=0   # z twice in a row: any other key takes the question back
    case "$KEY" in
      $'\e[A') CUR=$((CUR - 1)) ;;
      $'\e[B') CUR=$((CUR + 1)) ;;
      $'\e[C') cycle "$idx" 1 ;;
      $'\e[D') cycle "$idx" -1 ;;
      $'\e[1;2A'|$'\e[a') sec_jump -1 ;;
      $'\e[1;2B'|$'\e[b') sec_jump 1 ;;
      '[') sec_jump -1 ;;
      ']') sec_jump 1 ;;
      $'\e[<64;'*) CUR=$((CUR - 3)) ;;
      $'\e[<65;'*) CUR=$((CUR + 3)) ;;
      $'\e[<0;'*M|$'\e[<2;'*M) mouse_click "$KEY" ;;
      $'\e[<'*) ;;
      $'\e[5~') CUR=$((CUR - vp)) ;;
      $'\e[6~') CUR=$((CUR + vp)) ;;
      $'\e[H'|$'\e[1~') CUR=0 ;;
      $'\e[F'|$'\e[4~') CUR=$((n - 1)) ;;
      $'\t') tab_step 1 ;;
      $'\e[Z') tab_step -1 ;;
      1|2|3|4|5) tab_goto "$KEY" ;;
      __resize) TOP=0 ;;
      "") if [ "${T[idx]}" = text ]; then tui_edit_text "$idx"; else CUR=$((CUR + 1)); fi ;;
      y) set_val "$idx" yes ;;
      n) set_val "$idx" no ;;
      a) set_val "$idx" ask ;;
      e) set_val "$idx" skip ;;
      l) set_val "$idx" all ;;
      g) set_val "$idx" go ;;
      v) set_val "$idx" warn ;;
      m) set_val "$idx" smart ;;
      s) set_val "$idx" stop ;;
      t) set_val "$idx" notify ;;
      i) tui_info "$idx" ;;
      c) tui_diff ;;
      '?') COMPACT=$((1 - COMPACT))
           if [ "$ROWS" -lt 28 ]; then MSG="${DIM}small terminal: the panel stays compact${R}"; fi ;;
      f|/) tui_find_ask "$idx" ;;
      .) find_step 1 ;;
      ,) find_step -1 ;;
      u) if on_service "$idx"; then
           if [ "${VS[idx]-}" != "${SNAP_VS[idx]-}" ]; then VS[idx]=${SNAP_VS[idx]-}; CHG=1; MSG="${GRN}back to the value from the opening of the menu${R}"
           else MSG="${DIM}unchanged since the menu opened${R}"; fi
         elif [ "${V[idx]}" != "${SNAP_V[idx]-}" ]; then
           V[idx]=${SNAP_V[idx]-}; CHG=1; MSG="${GRN}back to the value from the opening of the menu${R}"
         else
           MSG="${DIM}unchanged since the menu opened${R}"
         fi ;;
      d) if on_service "$idx"; then
           rv=${SD[idx]:-${D[idx]}}
           if [ "${VS[idx]}" != "$rv" ]; then VS[idx]=$rv; DIRTY=1; CHG=1; MSG="${GRN}reset to default: $rv${R}"; else MSG="${DIM}already the default ($rv)${R}"; fi
         elif [ "${V[idx]}" != "${D[idx]}" ]; then
           V[idx]=${D[idx]}; DIRTY=1; CHG=1; MSG="${GRN}reset to default: ${D[idx]}${R}"
         else
           MSG="${DIM}already the default (${D[idx]})${R}"
         fi ;;
      z) if [ "$asked" != 1 ]; then
           zask=1; MSG="${YEL}press Z again to set ALL options to default${R}"
         else
           for ((n = 0; n < ${#K[@]}; n++)); do
             [ "${K[n]}" = svc.enable ] && continue
             V[n]=${D[n]}; VS[n]=""
             is_split "$n" && VS[n]=${SD[n]:-${D[n]}}
           done
           DIRTY=1; CHG=1; MSG="${YEL}all options set to default${R}"
         fi ;;
      '!')
        oldidx=$rk
        [ "$RONLY" = 1 ] && RONLY=0 || RONLY=1
        rebuild_cur "$oldidx"
        [ "$RONLY" = 1 ] && MSG="${DIM}only options that carry risk (! = all options)${R}"
        ;;
      w) if tui_save; then
           SAVED=1; snap_take; dirty_check; CONF_NEW=(); CONF_UNKNOWN=()
           MSG="${GRN}${B}saved${R}${DIM} (previous file: $CONF.bak)${R}"
         else
           MSG="${RED}${B}${SAVE_ERROR}${R}"
         fi ;;
      x) if tui_save; then SAVED=1; break; else MSG="${RED}${B}${SAVE_ERROR}${R}"; fi ;;
      q|$'\e')
        if [ "$DIRTY" = 1 ]; then
          ask_save
          case "$KEY" in
            y|Y) if tui_save; then SAVED=1; break; else MSG="${RED}${B}${SAVE_ERROR}${R}"; fi ;;
            n|N) # discarded: what follows (the service switch) goes by the saved values
                 [ "$SAVED" != 1 ] || { V=("${SNAP_V[@]}"); VS=("${SNAP_VS[@]}"); }
                 break ;;
            *)   MSG="" ;;
          esac
        else
          break
        fi
        ;;
    esac
    if [ "$CHG" = 1 ]; then
      sync_orphans "$prev_orph"
      dirty_check
      mouse_apply
      set_flags; tabs_visible; RHDR_OK=0
      case " ${TABLIST[*]} " in *" $TABID "*) ;; *) tab_set general ;; esac
      if [ "$F_AM$F_AURM$F_AURS$F_SVC$F_CHA$F_AB$F_HM$F_SM$F_NT" != "$oflags" ]; then rebuild_cur "$rk"; fi
    fi
    n=${#ITEMROWS[@]}
    [ "$CUR" -lt 0 ] && CUR=0
    [ "$CUR" -ge "$n" ] && CUR=$((n - 1))
  done

  TAKE_OK=0
  one_release
  trap - INT TERM WINCH
  tui_restore
  if [ "$moved" = 1 ]; then echo "AAU Config moved to another window."; return 3; fi
  [ "$SAVED" = 1 ] && result=0
  [ "$result" = 0 ] && echo "Saved: $CONF"
  return $result
}

# ====================================================================== listing / checks
list_items() {
  setup_colors
  local tab r idx first variants=0 basic=0 adv=0 x i pad
  RONLY=0
  set_flags
  risk_header; echo "$RHDR"
  if [ "${#CONF_NEW[@]}" -gt 0 ]; then
    echo "${YEL}new since the config was last saved (defaults in use): ${CONF_NEW[*]}${R}"
  fi
  if [ "${#CONF_UNKNOWN[@]}" -gt 0 ]; then
    echo "${YEL}keys in the config that this aau does not know (dropped on save, kept in $CONF.bak): ${CONF_UNKNOWN[*]}${R}"
  fi
  for tab in "${TAB_IDS[@]}"; do
    if [ "$tab" = service ] && [ "$F_SVC" != yes ]; then
      echo
      echo "${B}${CYN}══ Automatic ══${R}  ${DIM}hidden: the service is off (General tab: Automatic updates)${R}"
      continue
    fi
    TABID=$tab
    build_rows
    echo
    echo "${B}${CYN}══ ${TAB_TITLE[$tab]} ══${R}  ${DIM}${TAB_HINT[$tab]}${R}"
    for ((r = 0; r < ${#RTYPE[@]}; r++)); do
      case "${RTYPE[r]}" in
        h) sec_title "${RREF[r]}"; echo; echo "${B}${CYN}── ${ST} ──${R}" ;;
        i)
          idx=${RREF[r]}
          pad=""; item_nested "$idx" && pad="   "
          rowpill "$idx" 0
          colv "$idx"; risk_of "$idx" "$CV"; risk_set "$RISK"
          recv "$idx"
          first=${IDS[idx]%%;;*}
          printf '  %s%s %s  %s%s%s\n' "$pad" "$PV" "$RBAR" "$B" "${TI[idx]}" "$R"
          [ -n "${DE[idx]}" ] && wrap 88 "${DE[idx]}" | sed "s/^/${pad}      ${DIM}/; s/\$/${R}/"
          printf '%s      %sQuestion: "%s"   Recommended: %s%s\n' "$pad" "$DIM" "$first" "$RV" "$R"
          ;;
      esac
    done
  done
  for ((i = 0; i < ${#K[@]}; i++)); do
    variants=$((variants + 1))
    x=${IDS[i]//;;/$'\n'}; variants=$((variants + $(grep -c . <<<"$x") - 1))
    [ "${L[i]}" = b ] && basic=$((basic + 1)) || adv=$((adv + 1))
  done
  echo
  echo "${DIM}${#K[@]} menu entries ($basic basic, $adv advanced) cover $variants question texts;${R}"
  echo "${DIM}singular/plural variants of one question share a single entry; split questions show up in Service and in Manual.${R}"
}

# questions without a description (the menu shows a generic text for them): status 0 = none
undescribed() {
  local i n=0
  for ((i = 0; i < ${#K[@]}; i++)); do
    [ -n "${DE[i]}" ] && continue
    [ "${1:-}" = --catalog ] && [[ ${K[i]} == x.* ]] && continue   # --catalog: only the entries of the catalog
    n=$((n + 1))
    printf '%s\t%s\t%s\n' "${K[i]}" "${DOM[i]}" "${IDS[i]%%;;*}"
  done
  echo "$n question(s) without a description"
  [ "$n" -eq 0 ]
}

# self-test: for every text of every question, the FIRST rule that matches must be its own
check_rules() {
  grep -qP x <<<x 2>/dev/null || { echo "--check needs grep with -P (PCRE)" >&2; return 2; }
  local dom i j t sample hit tested=0 bad=0 n=${#K[@]}
  local -a RE=()
  for dom in Arch-Update pacman paru; do load_loc "$dom"; done
  for ((i = 0; i < n; i++)); do RE[i]=$(item_regex "$i"); done
  for ((i = 0; i < n; i++)); do
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      sample=$(sed -E 's/%[0-9]*\$?[-0-9.]*(ll|l|z)?[sdiu]/X/g' <<<"$t")
      if [ "${T[i]}" = list ]; then sample="-> $sample (e.g. 1 3 5):"; else sample=":: $sample [Y/n]"; fi
      hit=-1
      for ((j = 0; j < n; j++)); do
        [ "${T[j]}" = "${T[i]}" ] || continue
        if grep -qiP -e "${RE[j]}" <<<"$sample"; then hit=$j; break; fi
      done
      tested=$((tested + 1))
      if [ "$hit" != "$i" ]; then
        bad=$((bad + 1))
        if [ "$hit" -lt 0 ]; then echo "NO RULE MATCHES : \"$t\" (${K[i]})"
        else echo "WRONG RULE FIRST: \"$t\" (${K[i]}) is caught by ${K[hit]}"; fi
      fi
    done < <(item_texts "$i")
  done
  echo "Checked $tested question texts against $n rules: $bad problem(s)."
  [ "$bad" -eq 0 ]
}

# after "aau --config" saved: restart the service so it uses the new config at once
restart_after_config() {
  command -v systemctl >/dev/null 2>&1 || return 0
  local si want=yes
  si=$(idx_of svc.enable); [ "$si" -ge 0 ] && want=${V[si]}
  if [ "$want" = no ]; then
    [ -f "$AGENT_UNIT" ] || return 0
    if systemctl is-enabled --quiet aau-agent.service 2>/dev/null || systemctl is-active --quiet aau-agent.service 2>/dev/null; then
      echo "Service switched off: disabling and stopping aau-agent.service..."
      as_root systemctl disable --now aau-agent.service && echo "aau-agent.service disabled." \
        || echo "aau: could not disable aau-agent.service" >&2
    fi
    return 0
  fi
  if [ ! -f "$AGENT_UNIT" ]; then
    echo "Service switched on but not installed yet: installing it..."
    "$INSTALL_BIN" --install
    return 0
  fi
  local ai; ai=$(idx_of ab.enable); set_flags
  if [ "$ai" -ge 0 ] && [ "${V[ai]}" = yes ] && [ "$F_AURS" = yes ] && ! getent passwd aau-build >/dev/null 2>&1; then
    echo "AUR auto-build is on but the build user is missing: running aau --install..."
    "$INSTALL_BIN" --install
    return 0
  fi
  as_root systemctl enable --now aau-agent.service >/dev/null 2>&1
  # every run (root part, AUR check, AUR/Flatpak) reads the config again: no restart, and a restart
  # could cut a running update
  echo "Saved. The new settings apply from the next run (every run reads $CONF again)."
}

# ====================================================================== screen, pager, info, diff
# opt.mouse (AAU_CONFIG_MOUSE=0 overrides): take the mouse, or leave it to the terminal
mouse_apply() {
  local mi=${KIDX[opt.mouse]-} mouse=1
  [ -z "$mi" ] || [ "${V[mi]:-yes}" = yes ] || mouse=0
  if [ "${AAU_CONFIG_MOUSE:-$mouse}" = 0 ]; then printf '\e[?1003l\e[?1000l\e[?1006l'; else printf '\e[?1000h\e[?1006h\e[?1003h'; fi
}
scr_enter() {
  STTY_SAVED=$(stty -g 2>/dev/null) && stty -echo -icanon min 1 time 0 2>/dev/null
  tput smcup 2>/dev/null; tput civis 2>/dev/null
  mouse_apply
}
scr_leave() {
  printf '\e[?1003l\e[?1000l\e[?1006l'
  [ -z "${STTY_SAVED-}" ] || stty "$STTY_SAVED" 2>/dev/null
  tput rmcup 2>/dev/null; tput cnorm 2>/dev/null
}

# ====================================================================== popup (framed box inside the menu)
# vis_len TEXT -> VL: visible length (color codes are free)
vis_len() {
  local p=$1 pre rest
  while [[ $p == *$'\e['* ]]; do
    pre=${p%%$'\e['*}; rest=${p#*$'\e['}; p=$pre${rest#*m}
  done
  VL=${#p}
}

# popup_wrap WIDTH LINE: appends to PL; keeps the spacing, the indent and the colors
popup_wrap() {
  local w=$1 rest=$2 ind gap word line="" state="" before t seq has=0
  vis_len "$rest"
  if [ "$VL" -le "$w" ]; then PL+=("$rest"); return 0; fi
  ind=${rest%%[! ]*}; rest=${rest#"$ind"}
  [ "${#ind}" -lt $((w / 2)) ] || ind=""
  while [ -n "$rest" ]; do
    gap=${rest%%[! ]*}; rest=${rest#"$gap"}
    word=${rest%% *}; rest=${rest#"$word"}
    [ -n "$word" ] || break
    before=$state; t=$word
    while [[ $t == *$'\e['*m* ]]; do
      t=${t#*$'\e['}; seq=${t%%m*}; t=${t#*m}
      if [ -z "$seq" ] || [ "$seq" = 0 ]; then state=""; else state+=$'\e['${seq}m; fi
    done
    vis_len "$line$gap$word"
    if [ "$has" = 1 ] && [ "$VL" -le "$w" ]; then line+=$gap$word; continue; fi
    [ "$has" = 0 ] || PL+=("$line$R")
    line=$ind$before$word; has=1
    # one plain word longer than the box: cut it into pieces
    while [[ $word != *$'\e'* ]] && [ $((${#ind} + ${#word})) -gt "$w" ]; do
      PL+=("$ind$before${word:0:w-${#ind}}$R"); word=${word:w-${#ind}}
      line=$ind$before$word
    done
  done
  [ "$has" = 0 ] || PL+=("$line$R")
  return 0
}

# box_draw TITLE FOOTER WIDTH LINE...: framed box in the middle of the screen, one blank column on each side.
# Sets BOXY / BOXX (top left corner). FKEYS ("text|id", in footer order): the clickable parts of FOOTER.
box_draw() {
  local title=$1 foot=$2 iw=$3 l d pad out row rest e sub k
  shift 3
  FSPAN=()
  BOXY=$(((ROWS - $# - 2) / 2 + 1)); [ "$BOXY" -ge 1 ] || BOXY=1
  BOXX=$(((COLS - iw - 6) / 2 + 1)); [ "$BOXX" -ge 1 ] || BOXX=1
  title=${title:0:iw-2}; foot=${foot:0:iw-2}; row=$BOXY
  printf -v d '%*s' $((iw - 1 - ${#title})) ''; d=${d// /─}
  out=$'\e['"$row;$BOXX"'H'" ${CYN}┌─ ${B}${title}${R}${CYN} ${d}┐${R} "
  for l in "$@"; do
    row=$((row + 1))
    fit "$l" "$iw"; vis_len "$FIT"
    printf -v pad '%*s' $((iw - VL)) ''
    out+=$'\e['"$row;$BOXX"'H'" ${CYN}│${R} ${FIT}${R}${pad} ${CYN}│${R} "
  done
  row=$((row + 1))
  printf -v d '%*s' $((iw - 1 - ${#foot})) ''; d=${d// /─}
  FTXT=""; FROW=$row; FCOL=$((BOXX + 4)); rest=$foot
  for e in ${FKEYS[@]+"${FKEYS[@]}"}; do
    sub=${e%|*}
    [[ $rest == *"$sub"* ]] || continue
    fseg "" "$DIM" "${rest%%"$sub"*}"
    k=${sub%%: *}; fseg "${e##*|}" "$YEL$B" "$k" "$DIM" "${sub#"$k"}"   # the key in colour, what it does dim
    rest=${rest#*"$sub"}
  done
  fseg "" "$DIM" "$rest"
  out+=$'\e['"$row;$BOXX"'H'" ${CYN}└─ ${R}${FTXT}${CYN} ${d}┘${R} "
  printf '%s' "$out"
}

# tui_popup TITLE TEXT: box sized to the text, scrolls when it does not fit; Esc / q / Enter closes
tui_popup() {
  local title=$1 text=$2 l size="" top=0 n=0 vh=1 iw=20 maxw foot
  local -a src=() PL=()
  mapfile -t src <<<"$text"
  SKIP=0; HOVER=""
  [ "${POPUP_OVER:-0}" = 1 ] || render   # over another box: that box stays on the screen around this one
  INBOX=1
  while :; do
    if [ "$size" != "$ROWS/$COLS" ]; then
      size=$ROWS/$COLS
      maxw=$((COLS - 6)); [ "$maxw" -le 96 ] || maxw=96; [ "$maxw" -ge 20 ] || maxw=20
      PL=(); for l in "${src[@]}"; do popup_wrap "$maxw" "$l"; done
      n=${#PL[@]}
      vh=$((ROWS - 4)); [ "$n" -ge "$vh" ] || vh=$n; [ "$vh" -ge 1 ] || vh=1
      iw=$((${#title} + 2))
      for l in "${PL[@]}"; do vis_len "$l"; [ "$VL" -le "$iw" ] || iw=$VL; done
      [ "$iw" -ge 40 ] || iw=40
      [ "$iw" -le "$maxw" ] || iw=$maxw
    fi
    [ "$top" -le $((n - vh)) ] || top=$((n - vh))
    [ "$top" -ge 0 ] || top=0
    foot="Esc / q / Enter: close"; FKEYS=("$foot|esc")
    if [ "$n" -gt "$vh" ]; then
      foot="↑↓ PgUp PgDn $((top + 1))-$((top + vh))/$n · Esc: close"
      FKEYS=("↑|up" "↓|down" "PgUp|pgup" "PgDn|pgdn" "Esc: close|esc")
    fi
    box_draw "$title" "$foot" "$iw" "${PL[@]:top:vh}"
    HOVERABLE=1; read_key || break
    HOVERABLE=0
    foot_click "$KEY"   # a hint of the footer; a click anywhere else still closes
    fold_key
    case "$KEY" in
      ""|$'\e'|q|i|c|$'\e[<0;'*M|$'\e[<2;'*M) break ;;
      $'\e[A') top=$((top - 1)) ;;
      $'\e[B') top=$((top + 1)) ;;
      $'\e[<64;'*) top=$((top - 3)) ;;
      $'\e[<65;'*) top=$((top + 3)) ;;
      $'\e[5~') top=$((top - vh)) ;;
      $'\e[6~') top=$((top + vh)) ;;
      $'\e[H'|$'\e[1~') top=0 ;;
      $'\e[F'|$'\e[4~') top=$n ;;
      __resize) render ;;
    esac
  done
  SKIP=0; INBOX=0; HOVERABLE=0; HOVER=""; FKEYS=()
  return 0
}

# i: the whole description, the question texts and the risk of every value
tui_info() {
  local i=$1 txt out w
  w=$((COLS - 8)); [ "$w" -le 90 ] || w=90
  txt=${DE[i]}
  [ -n "$txt" ] || txt="No description yet. This question comes from the ${DOM[i]} translation file and is rarely seen. If you do not know what it does, leave it on \"ask\": then you decide every time it appears."
  out=$(
    printf '%s(%s)%s\n\n' "$DIM" "${K[i]}" "$R"
    pane_lines "$i" 500   # wide: nothing cut; popup_wrap folds the lines
    ! is_split "$i" || printf '%s\n\n' "${PANE[0]}"
    wrap "$w" "$txt" | sed 's/ *$//'
    printf '\n'
    [ "${K[i]}" != ab.pkgs ] || { ab_modes_text; printf '\n'; }
    if [ "${T[i]}" = text ]; then
      printf 'Current: %s\n' "${V[i]:-(none)}"
    else
      colv "$i"; recv "$i"
      printf 'Current: %s    Recommended: %s\n' "$CV" "$RV"
    fi
    if [ -n "${IDS[i]}" ] && [ "${T[i]}" != opt ] && [ "${T[i]}" != text ]; then
      printf '\nQuestion text(s) this rule answers:\n'
      printf '%s\n' "${IDS[i]//;;/$'\n'}" | sed 's/^/  "/; s/$/"/'
    fi
    printf '\n'
    for w in "${PANE[@]:PHINT}"; do [[ -z $w || $w == "  Current: "* ]] || printf '%s\n' "$w"; done
    PANE=(); pane_risk "$i"
    printf '%s\n' "${PANE[@]}"
  )
  tui_popup "${TI[i]}" "$out"
}

# d: what differs from the moment the menu opened
tui_diff() {
  local i out="" n=0
  for ((i = 0; i < ${#K[@]}; i++)); do
    if [ "${V[i]}" != "${SNAP_V[i]-}" ]; then
      out+="${K[i]}: ${SNAP_V[i]:-(none)}  →  ${V[i]:-(none)}"$'\n'; n=$((n + 1))
    fi
    if [ "${VS[i]-}" != "${SNAP_VS[i]-}" ]; then
      out+="${K[i]}@service: ${SNAP_VS[i]:-(none)}  →  ${VS[i]:-(none)}"$'\n'; n=$((n + 1))
    fi
  done
  if [ "$n" -eq 0 ]; then MSG="${DIM}no changes since the menu opened${R}"; return 0; fi
  tui_popup "Changes since the menu opened ($n), not saved yet" "${out%$'\n'}"
}

# [ ] / Shift+Up / Shift+Down: first item of the next / previous section
sec_jump() { # +1 / -1
  local r start=${ITEMROWS[CUR]} target=-1 n cur_h=-1 prev_h=-1
  if [ "$1" -gt 0 ]; then
    for ((r = start + 1; r < ${#RTYPE[@]}; r++)); do
      [ "${RTYPE[r]}" = h ] && { target=$((r + 1)); break; }
    done
  else
    for ((r = 0; r <= start; r++)); do
      [ "${RTYPE[r]}" = h ] && { prev_h=$cur_h; cur_h=$r; }
    done
    if [ "$cur_h" -ge 0 ] && [ $((cur_h + 1)) -lt "$start" ]; then target=$((cur_h + 1))
    elif [ "$prev_h" -ge 0 ]; then target=$((prev_h + 1)); fi
  fi
  [ "$target" -ge 0 ] || return 0
  for ((n = 0; n < ${#ITEMROWS[@]}; n++)); do
    [ "${ITEMROWS[n]}" = "$target" ] && { CUR=$n; return 0; }
  done
  return 0
}

# ====================================================================== search (/)
# every option that matches Q in its key, title or description, over all visible tabs -> FOUND ("<tab> <index>")
find_collect() { # query
  local q=${1,,} t r i hay save=$TABID
  FOUND=()
  for t in "${TABLIST[@]}"; do
    TABID=$t; build_rows
    for r in "${ITEMROWS[@]}"; do
      i=${RREF[r]}
      hay="${K[i]} ${TI[i]} ${DE[i]}"; hay=${hay,,}
      [[ $hay == *"$q"* ]] && FOUND+=("$t $i")
    done
  done
  TABID=$save; build_rows
  return 0
}

find_goto() { # position in FOUND
  local t i n
  read -r t i <<<"${FOUND[$1]}"
  tab_set "$t"
  for ((n = 0; n < ${#ITEMROWS[@]}; n++)); do
    [ "${RREF[${ITEMROWS[n]}]}" = "$i" ] && { CUR=$n; break; }
  done
  TOP=0
}

find_step() { # +1 / -1
  local n p last=${FOUND[FPOS]-}
  if [ -z "$SEARCH_Q" ]; then MSG="${DIM}no search yet (/ = find)${R}"; return 0; fi
  # changed values may have hidden a tab or an option of the old matches
  find_collect "$SEARCH_Q"
  n=${#FOUND[@]}
  if [ "$n" -eq 0 ]; then MSG="${YEL}nothing matches \"$SEARCH_Q\"${R}"; return 0; fi
  for ((p = 0; p < n; p++)); do [ "${FOUND[p]}" != "$last" ] || FPOS=$p; done
  FPOS=$(( (FPOS + $1 + n) % n ))
  find_goto "$FPOS"
  MSG="${DIM}match $((FPOS + 1))/$n of \"$SEARCH_Q\"${R}"
}

tui_find_ask() { # current item index
  local idx=$1 q n p iw off field pad EB EP
  EB=$SEARCH_Q; EP=${#EB}
  SKIP=0; HOVER=""
  render
  printf '\e[?25h'
  INBOX=1
  while :; do
    iw=$((COLS - 6)); [ "$iw" -le 50 ] || iw=50; [ "$iw" -ge 20 ] || iw=20
    off=$((EP - iw + 1)); [ "$off" -ge 0 ] || off=0
    field=${EB:off:iw}
    printf -v pad '%*s' $((iw - ${#field})) ''
    FKEYS=("Enter: find|enter" "Esc: cancel|esc" "Ctrl-U: clear|ctrlu")
    box_draw "Find an option" "Enter: find · Esc: cancel · Ctrl-U: clear" "$iw" \
      "${DIM}key, title or description; empty = clear${R}" \
      "${DIM}then . and , = next / previous match${R}" \
      "$REV$field$pad$R"
    printf '\e[%d;%dH' $((BOXY + 3)) $((BOXX + 3 + EP - off))
    HOVERABLE=1; read_key || { KEY=$'\e'; }
    HOVERABLE=0
    foot_click "$KEY"
    case "$KEY" in
      "") break ;;
      $'\e') printf '\e[?25l'; INBOX=0; HOVER=""; FKEYS=(); MSG="${DIM}cancelled${R}"; return 0 ;;
      __resize) render ;;
      $'\e[D') [ "$EP" -le 0 ] || EP=$((EP - 1)) ;;
      $'\e[C') [ "$EP" -ge "${#EB}" ] || EP=$((EP + 1)) ;;
      $'\e[H'|$'\e[1~'|$'\x01') EP=0 ;;
      $'\e[F'|$'\e[4~'|$'\x05') EP=${#EB} ;;
      $'\e[3~') edit_delete ;;
      $'\x7f'|$'\b') edit_backspace ;;
      $'\x15') EB=""; EP=0 ;;
      $'\x17') edit_delword ;;
      $'\e['*|$'\eO'*) ;;
      *) if [ "${#KEY}" -eq 1 ] && [[ $KEY != [[:cntrl:]] ]] && [ "${#EB}" -lt 100 ]; then edit_insert "$KEY"; fi ;;
    esac
  done
  printf '\e[?25l'
  INBOX=0; HOVER=""; FKEYS=()
  q=$(printf '%s' "$EB" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  if [ -z "$q" ]; then SEARCH_Q=""; FOUND=(); FPOS=0; MSG="${DIM}search cleared${R}"; return 0; fi
  SEARCH_Q=$q
  find_collect "$q"
  n=${#FOUND[@]}
  if [ "$n" -eq 0 ]; then MSG="${YEL}nothing matches \"$q\"${R}"; return 0; fi
  FPOS=0
  for ((p = 0; p < n; p++)); do
    [ "${FOUND[p]}" = "$TABID $idx" ] && FPOS=$(( (p + 1) % n ))
  done
  find_goto "$FPOS"
  MSG="${DIM}match $((FPOS + 1))/$n${R}"
}

# ====================================================================== conflicts and missing programs
kget() { local i=${KIDX[$1]-}; KG=""; [ -z "$i" ] || KG=${V[i]}; return 0; }
need_cmd() { local c; for c; do command -v "$c" >/dev/null 2>&1 || MISS+="${MISS:+ }$c"; done; return 0; }

# item_warn IDX -> IW: one line about a setting that contradicts another one, or needs a program that is not here
item_warn() {
  local i=$1 k t ab a1 a2 m="" value service_value
  local -a w=()
  k=${K[i]}
  IW=""; MISS=""
  value=${V[i]}
  kget ab.enable; ab=$KG
  case "$k" in
    nt.reboot)
      i=${KIDX[au.reboot]:--1}; service_value=""
      [ "$i" -lt 0 ] || service_value=${VS[i]}
      if [ -z "$service_value" ] && [ "$i" -ge 0 ]; then service_value=$(svc_norm au.reboot "${V[i]}"); fi
      if [ "$value" = no ] && [ "$service_value" = warn ]; then m="au.reboot@service=warn, but nt.reboot=no: reboot-needed notices are hidden"; fi ;;
    nt.needs)
      if [ "$value" = no ]; then
        for t in au.news au.services au.pacnew au.orphans pm.install pm.pgp pm.replace pm.remove pm.delete pm.provider; do
          i=${KIDX[$t]:--1}
          [ "$i" -ge 0 ] || continue
          service_value=${VS[i]:-${V[i]}}
          if [ -z "${VS[i]-}" ]; then service_value=$(svc_norm "$t" "${V[i]}"); fi
          [ "$service_value" != stop ] || { m="needs-you notifications are off, but $t stops the service"; break; }
        done
      fi ;;
    au.orphans|au.pacnew|nt.waiting)
      kget nt.waiting
      if [ "$KG" = no ]; then
        for t in au.orphans au.pacnew; do
          i=${KIDX[$t]:--1}
          [ "$i" -ge 0 ] || continue
          service_value=${VS[i]:-$(svc_norm "$t" "${V[i]}")}
          if [ "$service_value" = notify ]; then m="$t is notify for the service, but Things waiting for you (nt.waiting) = no: the reminder is never shown"; break; fi
        done
      fi ;;
    ab.cpuwait|ab.cpucore|ab.cputotal)
      kget ab.cpuwait; a1=$KG; kget ab.cpucore; a2=$KG; kget ab.cputotal; t=$KG
      if [ "$a1" = yes ] && [ "$a2" = 0 ] && [ "$t" = 0 ]; then m="Both CPU limits are 0: nothing is checked"; fi ;;
    nt.hook)
      if [ "$value" = only ] && ! hook_check; then m="only, but the hook cannot run: the desktop is used instead"; fi ;;
    nt.success)
      kget nt.level
      if [ "$value" = no ] && [ "$KG" = alert ]; then m="no is redundant at level alert: alert already hides routine reports"; fi ;;
    nt.level)
      kget nt.success
      if [ "$value" = alert ] && [ "$KG" = no ]; then m="After a trouble-free update = no is redundant at level alert (alert already hides routine reports)"; fi ;;
    ab.enable|ab.pkgs)
      kget ab.pkgs; a1=$KG
      if [ "$ab" = yes ] && [ -z "$a1" ]; then
        m="Auto-build is on, but no package is checked: nothing will be built"
      fi
      if [ -z "$m" ]; then
        read -ra w <<<"$a1"
        for t in ${w[@]+"${w[@]}"}; do
          case "${t%%:*}" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) m="${t%%:*}: only -git VCS packages are built by the service"; break ;; esac
        done
      fi ;;
  esac
  if [ -z "$m" ] && [ "$ab" = yes ]; then
    case "$k" in
      ab.enable|aur.enable|aur.master)
        if [ "$F_AURS" != yes ]; then m="Auto-build is on, but AUR is off in the service: nothing will be built"; fi ;;
    esac
  fi
  if [ -z "$m" ]; then
    case "$k" in
      ck.scan|ck.atoll|ck.vaur|ck.chaotic|aur.master|aur.enable)
        kget ck.scan; a1=$KG; kget ck.atoll; a2=$KG
        kget ck.vaur
        if [ "$a1" = no ] && [ "$a2" = no ] && [ "$KG" != yes ] && ck_relevant; then
          m="Both checks (aur-scanner and Atoll) are off: the package check does nothing"
        fi ;;
    esac
  fi
  case "$k" in
    ck.scan)    kget ck.scan; [ "$KG" != yes ] || need_cmd aur-scan ;;
    ck.vaur)    kget ck.vaur; [ "$KG" != yes ] || need_cmd curl jq ;;
    ck.atoll)   kget ck.atoll; [ "$KG" != yes ] || need_cmd curl jq git ;;
    ab.enable)  if [ "$ab" = yes ]; then
                  need_cmd git curl jq makepkg fakeroot unshare runuser timeout vercmp pkill pgrep nice ionice chrt
                  kget ck.scan; [ "$KG" != yes ] || need_cmd aur-scan
                fi ;;
    aur.enable) [ "$F_AURM" != yes ] || need_cmd paru ;;
    au.pacnew)  kget au.pacnew; [ "$KG" = no ] || need_cmd pacdiff ;;
    au.cache)   kget au.cache; [ "$KG" = no ] || need_cmd paccache ;;
    au.news)    kget au.news; [ "$KG" = skip ] || need_cmd python3 ;;
  esac
  [ -z "$MISS" ] || m+="${m:+  ·  }missing on this machine: $MISS"
  IW=$m
  return 0
}

# ====================================================================== command line: --get / --set / --diff
# 0 = VALUE is allowed for the item (s = 1: the service column)
cli_valid() { # idx service(0|1) value
  local i=$1 s=$2 v=$3 o opts
  case "${K[i]}" in
    svc.enable)  return 1 ;;   # the real state lives in systemd, not in the file
    svc.every)   valid_interval "$v"; return ;;
    ab.cooldown) [[ $v =~ ^[0-9]{1,3}$ ]]; return ;;
    au.keepn)    [[ $v =~ ^[1-9][0-9]?$ ]]; return ;;
    nt.warnmax)  [[ $v =~ ^([1-9]|1[0-9]|20)$ ]]; return ;;
    nt.stale)    valid_stale "$v"; return ;;
    svc.bootdelay) valid_stale "$v"; return ;;
    nt.repeat|nt.remind) valid_interval "$v"; return ;;
    ab.minmem)   valid_gb "$v"; return ;;
    ab.cpucore|ab.cputotal|up.minbat|ab.minbat) valid_pct "$v"; return ;;
    ab.cpuwin)   valid_win "$v"; return ;;
    ab.retry)    valid_retry "$v"; return ;;
    up.hours)    valid_hwin "$v"; return ;;
    ab.timeout)  valid_hours "$v"; return ;;
    au.keep)     [ -n "$v" ] && [ "$(clean_list "$v")" = "$v" ]; return ;;
  esac
  if [ "${T[i]}" = text ]; then [ "$(clean_list "$v" "${K[i]}")" = "$v" ]; return; fi
  if [ "$s" = 1 ]; then opts=$(sopts_of "$i"); else opts=$(opts_of "$i"); fi
  for o in $opts; do [ "$o" = "$v" ] && return 0; done
  return 1
}

cli_get() { # key[@service]
  local k=${1:-} s=0 i
  [ -n "$k" ] || { echo "usage: aau-config --get key[@service]" >&2; return 1; }
  if [[ $k == *@service ]]; then s=1; k=${k%@service}; fi
  i=$(idx_of "$k")
  [ "$i" -ge 0 ] || { echo "aau-config: unknown key: $k" >&2; return 1; }
  if [ "$s" = 1 ]; then
    is_split "$i" || { echo "aau-config: $k has no separate service value" >&2; return 1; }
    printf '%s\n' "${VS[i]}"
  else
    printf '%s\n' "${V[i]}"
  fi
}

cli_set() { # key=value[@service form: key@service=value] ...
  local a k v i s oi po done_=""
  [ $# -gt 0 ] || { echo "usage: aau-config --set key=value [key@service=value ...]" >&2; return 1; }
  setup_colors; set_flags
  for a in "$@"; do
    case "$a" in *=*) ;; *) echo "aau-config: expected key=value, got: $a" >&2; return 1 ;; esac
    k=${a%%=*}; v=${a#*=}; s=0
    if [[ $k == *@service ]]; then s=1; k=${k%@service}; fi
    i=$(idx_of "$k")
    [ "$i" -ge 0 ] || { echo "aau-config: unknown key: $k" >&2; return 1; }
    if [ "$s" = 1 ]; then
      is_split "$i" || { echo "aau-config: $k has no separate service value" >&2; return 1; }
      # "ask" and the like are translated; anything else stays as typed and is refused below
      case " $(opts_of "$i") $(sopts_of "$i") " in
        *" $v "*) v=$(svc_norm "$k" "$v") ;;
        *) [ "$k:$v" != au.orphans:stop ] || v=notify ;;
      esac
    fi
    if [ "$k" = svc.enable ]; then
      echo "aau-config: svc.enable is the state of the systemd service, not a value of the config file: use aau --install / aau --remove (or the Automatic updates switch in aau --config)" >&2
      return 1
    fi
    cli_valid "$i" "$s" "$v" || { echo "aau-config: invalid value for $k: $v" >&2; return 1; }
    oi=${KIDX[au.orphans]:--1}
    po=; [ "$oi" -ge 0 ] && po="${V[oi]}|${VS[oi]}"
    if [ "$s" = 1 ]; then VS[i]=$v; else V[i]=$v; fi
    MSG=""; sync_orphans "$po"
    done_+="set $k$([ "$s" = 1 ] && echo @service)=$v"$'\n'
    [ -z "$MSG" ] || done_+="  $MSG"$'\n'
  done
  local rc=0
  save_config || rc=$?
  [ "$rc" != 3 ] || { echo "aau-config: $CONF was saved by someone else meanwhile, nothing was changed: run the command again" >&2; return 1; }
  [ "$rc" = 0 ] || { echo "aau-config: could not save $CONF" >&2; return 1; }
  printf '%s' "$done_"   # only now: a later value may be refused, or the save may fail
  sync_desktop_entries || { echo "aau-config: settings were saved, but desktop entries could not be updated" >&2; return 1; }
  echo "Saved: $CONF"
}

cli_diff() {
  local i n=0 sd
  for ((i = 0; i < ${#K[@]}; i++)); do
    [ "${K[i]}" = svc.enable ] && continue
    if [ "${V[i]}" != "${D[i]}" ]; then
      printf '%s=%s   (recommended: %s)\n' "${K[i]}" "${V[i]}" "${D[i]}"; n=$((n + 1))
    fi
    if is_split "$i"; then
      sd=${SD[i]:-${D[i]}}
      if [ "${VS[i]}" != "$sd" ]; then
        printf '%s@service=%s   (recommended: %s)\n' "${K[i]}" "${VS[i]}" "$sd"; n=$((n + 1))
      fi
    fi
  done
  [ "$n" -gt 0 ] || echo "no differences from the recommended values"
  return 0
}
