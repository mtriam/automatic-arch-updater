# ============================================================ aurck (built in)
# AUR sanity check + aur-scan security scan, run before every update (as the normal user).
# It was the separate "aurck" script; now it lives here: "aau --aurck [-v] [package...]" runs it
# by hand, AAU_AURCK=0 skips it. Needs curl, jq, git (+ aur-scan for the security scan).
read -r -d '' AURCK_SH <<'AURCKEOF'
# aurck [-v] [--vaur] [package...]
#   --vaur, AURCK_VAUR=1    also require the package to be safe and current in VAUR (curl, jq)
#   AURCK_VAUR_URL=url      VAUR (default: https://vaur.butterfly.so)
#   no arguments: pacman -Qm plus packages installed from chaotic-aur,
#   minus the built-in and file ignore lists
#   -v, --versions          also compare versions (installed vs Atoll); off by default,
#                           because differing versions are normal for AUR packages
#   ATOLL_CHAOTIC=0         skip the chaotic-aur packages
#   AURCK_AUR=0             skip the AUR packages (pacman -Qm): only chaotic-aur is checked
#   ATOLL_CHAOTIC_REPO=x    repo name as shown in "Installed From" (default: chaotic-aur)
#   ATOLL_JOBS=N            parallel git checks (default: 16)
#   ATOLL_GIT_TIMEOUT=S     per-package git timeout in seconds (default: 25)
#   AURCK_SCAN=0            disable the aur-scan security scan
#   AURCK_ATOLL=0           skip the Atoll mirror check (RPC + git; curl/jq/git not needed)
#   AURCK_SCAN_BIN=path     aur-scan binary (default: aur-scan)
#   AURCK_SCAN_JOBS=N       parallel aur-scan runs (default: 16)
#   AURCK_SCAN_FAIL_ON=lvl  critical|high|medium|low|info (default: high)
#   AURCK_SCAN_TIMEOUT=S    per-package aur-scan timeout in seconds (default: 90)
#   NO_COLOR=1              disable colors
#   AURCK_AUR_URL=url       the real AUR, asked about foreign packages that Atoll does not have
#   AURCK_DIRS=lines        "NAME DIRECTORY" of local packages: the recipe there is scanned
#   AURCK_SEEN=lines        history, "aur NAME" or "local NAME" (AURCK_SEEN_FD=1: new lines go to fd 3)
# exit: 0 all fine, 1 problems found, 2 usage/tool/RPC error,
#       3 nothing wrong found but aur-scan could not reach AUR (packages not scanned)
set -u
export LC_ALL=C   # stable pacman field names + consistent sort/comm
export GIT_TERMINAL_PROMPT=0
SECONDS=0

BASE="${ATOLL_URL:-https://atoll.seafoam-labs.org}"; BASE="${BASE%/}"
IGNORE="${ATOLL_IGNORE:-${XDG_CONFIG_HOME:-$HOME/.config}/atoll-check/ignore}"
CHAOTIC_REPO="${ATOLL_CHAOTIC_REPO:-chaotic-aur}"
JOBS="${ATOLL_JOBS:-16}"
SCAN_ON="${AURCK_SCAN:-1}"
ATOLL_ON="${AURCK_ATOLL:-1}"; [ "$ATOLL_ON" = 0 ] || ATOLL_ON=1
SCAN_BIN="${AURCK_SCAN_BIN:-aur-scan}"
SCAN_JOBS="${AURCK_SCAN_JOBS:-16}"
SCAN_FAIL_ON="${AURCK_SCAN_FAIL_ON:-high}"
SCAN_TIMEOUT="${AURCK_SCAN_TIMEOUT:-90}"
VERBOSE="${AURCK_VERBOSE:-0}"
VAUR_ON="${AURCK_VAUR:-0}"
VAUR_URL="${AURCK_VAUR_URL:-https://vaur.butterfly.so}"; VAUR_URL="${VAUR_URL%/}"
export BASE SCAN_BIN SCAN_FAIL_ON SCAN_TIMEOUT
export GIT_TIMEOUT="${ATOLL_GIT_TIMEOUT:-25}"
RPC_CHUNK=100   # packages per RPC request (keeps the URL short)

die() { echo "aurck: $*" >&2; exit 2; }

# option parsing: -v/--versions, everything else is a package name
pk=()
for a in "$@"; do
  case $a in
    -v|--versions) VERBOSE=1 ;;
    --vaur) VAUR_ON=1 ;;
    *) pk+=("$a") ;;
  esac
done
set -- ${pk[@]+"${pk[@]}"}
[ "$VAUR_ON" = 1 ] || VAUR_ON=0

# required tools and sane numeric settings, before anything is started
need="pacman xargs timeout setsid pkill awk sort comm"
[ "$ATOLL_ON" != 0 ] && need="curl jq git $need"
[ "$ATOLL_ON" = 0 ] && [ "$VAUR_ON" = 1 ] && need="curl jq $need"
for t in $need; do
  command -v "$t" >/dev/null 2>&1 || die "required tool not found: $t"
done
posint() { [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || die "$1 must be a positive integer (got: '${2:-}')"; }
posint ATOLL_JOBS "$JOBS"
posint ATOLL_GIT_TIMEOUT "$GIT_TIMEOUT"
if [ "$SCAN_ON" != 0 ]; then
  posint AURCK_SCAN_JOBS "$SCAN_JOBS"
  posint AURCK_SCAN_TIMEOUT "$SCAN_TIMEOUT"
  case $SCAN_FAIL_ON in
    critical|high|medium|low|info) ;;
    *) die "AURCK_SCAN_FAIL_ON must be critical|high|medium|low|info (got: '$SCAN_FAIL_ON')" ;;
  esac
fi

if [ "$ATOLL_ON" = 0 ] && [ "$SCAN_ON" = 0 ] && [ "$VAUR_ON" = 0 ]; then
  echo "aurck: the Atoll check and aur-scan are both off in the config: nothing to check."
  exit 0
fi
if [ "${AURCK_AUR:-1}" = 0 ] && [ "${ATOLL_CHAOTIC:-1}" = 0 ] && [ $# -eq 0 ]; then
  echo "aurck: AUR and chaotic-aur are both off in the config: nothing to check."
  exit 0
fi

# packages never worth checking: not in AUR by design (chaotic-mirrorlist), or the updater itself (aau),
# which comes from its own PKGBUILD and is the code root runs anyway, so the check cannot vouch for it
BUILTIN_IGNORE=(chaotic-mirrorlist aau)

# colors only on a terminal and when NO_COLOR is unset
if { [ -t 1 ] || [ "${AURCK_COLOR:-}" = 1 ]; } && [ -z "${NO_COLOR:-}" ]; then
  C_OK=$'\e[32m'; C_BAD=$'\e[31m'; C_WARN=$'\e[33m'; C_DIM=$'\e[2m'; C_OFF=$'\e[0m'
else
  C_OK=""; C_BAD=""; C_WARN=""; C_DIM=""; C_OFF=""
fi
colorize() {
  if [ -n "$C_OFF" ]; then
    sed -e "s/\[CRITICAL\]/${C_BAD}&${C_OFF}/" \
        -e "s/\[HIGH\]/${C_BAD}&${C_OFF}/" \
        -e "s/\[MEDIUM\]/${C_WARN}&${C_OFF}/"
  else
    cat
  fi
}

# padn TEXT WIDTH VISIBLE_LEN: TEXT followed by spaces up to WIDTH visible columns
padn() {
  local k=$(( $2 - $3 ))
  [ "$k" -lt 0 ] && k=0
  printf '%s%*s' "$1" "$k" ""
}

add_note() { note+="${note:+ }$1"; }

# background jobs run in their own session (setsid), so on exit, error or Ctrl-C the
# whole tree (xargs, bash, timeout, git, aur-scan) is stopped, not only xargs.
# (A process group is not enough: timeout moves its command into a group of its own.)
tmp=$(mktemp -d) || exit 2
export tmp
bg_pids=()
cleanup() {
  local p
  for p in ${bg_pids[@]+"${bg_pids[@]}"}; do
    # repeat: a child forked while the signal is on its way would otherwise escape
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      pkill -TERM -s "$p" 2>/dev/null || break
      sleep 0.1
    done
    pkill -KILL -s "$p" 2>/dev/null
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# "name<TAB>version" of the packages in a `pacman -Qi` dump that were installed from $CHAOTIC_REPO
qi_from_repo() {
  awk -v RS= -F'\n' -v repo="$CHAOTIC_REPO" '{
    n=""; v=""; r=""
    for (i=1;i<=NF;i++) { x=$i; sub(/^[^:]*: /,"",x)
      if ($i ~ /^Name /) n=x
      else if ($i ~ /^Version /) v=x
      else if ($i ~ /^Installed From /) r=x }
    if (r==repo) print n "\t" v }' "$1"
}

declare -A inst idx srv src
# checks a listed package does not get (only when no names are given)
declare -A noatoll=() novaur=() noscan=()
n_chaotic=0
if [ $# -gt 0 ]; then
  for n; do
    [[ $n =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]] || { echo "skipped invalid name: $n" >&2; continue; }
    inst[$n]=$(pacman -Q -- "$n" 2>/dev/null | awk '{print $2}')
  done

  # source detection works the same for explicit names: mark the installed ones that came from chaotic-aur
  if [ "${ATOLL_CHAOTIC:-1}" != 0 ] && [ -n "${inst[*]+x}" ]; then
    instd=()
    for n in "${!inst[@]}"; do [ -n "${inst[$n]}" ] && instd+=("$n"); done
    if [ ${#instd[@]} -gt 0 ]; then
      mapfile -t cand < <(comm -12 <(printf '%s\n' "${instd[@]}" | sort) <(pacman -Slq "$CHAOTIC_REPO" 2>/dev/null | sort))
      if [ ${#cand[@]} -gt 0 ]; then
        pacman -Qi -- "${cand[@]}" > "$tmp/qi" 2>/dev/null
        while IFS=$'\t' read -r n v; do
          [ -n "${inst[$n]+x}" ] || continue
          src[$n]=$CHAOTIC_REPO
          n_chaotic=$((n_chaotic + 1))
        done < <(qi_from_repo "$tmp/qi")
      fi
    fi
  fi
else
  pats=("${BUILTIN_IGNORE[@]}")
  [ -f "$IGNORE" ] && mapfile -t -O "${#pats[@]}" pats < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$IGNORE")
  if [ -n "${AAU_AURCK_IGNORE:-}" ]; then read -ra _extra <<<"$AAU_AURCK_IGNORE"; pats+=("${_extra[@]}"); fi
  # an entry is a name or glob, optionally with the checks to skip ("foo:scan,vaur"); entries add up.
  # 0 = every check is skipped: the package is left out
  ignored() {
    local p c got="" re='^(.*):((atoll|vaur|scan)(,(atoll|vaur|scan))*)$'
    for p in "${pats[@]}"; do
      c=atoll,vaur,scan
      if [[ $p =~ $re ]]; then p=${BASH_REMATCH[1]}; c=${BASH_REMATCH[2]}; fi
      [[ $1 == $p ]] && got+=",$c"   # glob intentionally unquoted
    done
    [[ $got == *atoll* && $got == *vaur* && $got == *scan* ]] && return 0
    [[ $got != *atoll* ]] || noatoll[$1]=1
    [[ $got != *vaur* ]] || novaur[$1]=1
    [[ $got != *scan* ]] || noscan[$1]=1
    return 1
  }

  # gather in parallel: foreign packages and chaotic candidates
  if [ "${AURCK_AUR:-1}" != 0 ]; then
    pacman -Qm > "$tmp/foreign" 2>/dev/null &
  else
    : > "$tmp/foreign"
  fi
  if [ "${ATOLL_CHAOTIC:-1}" != 0 ]; then
    (
      mapfile -t cand < <(comm -12 <(pacman -Qq | sort) <(pacman -Slq "$CHAOTIC_REPO" 2>/dev/null | sort))
      [ ${#cand[@]} -gt 0 ] && pacman -Qi -- "${cand[@]}" > "$tmp/qi" 2>/dev/null
    ) &
  fi
  wait

  while read -r n v; do
    ignored "$n" && continue
    inst[$n]=$v
  done < "$tmp/foreign"

  if [ -s "$tmp/qi" ]; then
    grep -q '^Installed From' "$tmp/qi" \
      || echo "warning: pacman -Qi has no 'Installed From' field; chaotic packages not detected" >&2
    while IFS=$'\t' read -r n v; do
      ignored "$n" && continue
      inst[$n]=$v; src[$n]=$CHAOTIC_REPO
      n_chaotic=$((n_chaotic + 1))
    done < <(qi_from_repo "$tmp/qi")
  fi
fi
# safe emptiness test for an associative array under set -u
[ -n "${inst[*]+x}" ] || { echo "No packages to check."; exit 0; }
mapfile -t names < <(printf '%s\n' "${!inst[@]}" | sort)
printf '%s\n' "${names[@]}" > "$tmp/names"

# 1) index (RPC) in chunks, validated
atoll_names=()
for n in "${names[@]}"; do [ -n "${noatoll[$n]:-}" ] || atoll_names+=("$n"); done
: > "$tmp/idx"
for ((off = 0; ATOLL_ON && off < ${#atoll_names[@]}; off += RPC_CHUNK)); do
  args=(); for n in "${atoll_names[@]:off:RPC_CHUNK}"; do args+=(--data-urlencode "arg[]=$n"); done
  out=$(curl -gfsS -m 20 -G "$BASE/rpc" -d v=5 -d type=info "${args[@]}") \
    || die "RPC request failed ($BASE/rpc)"
  err=$(jq -r 'if (.results | type) == "array" then empty else (.error // "no results array in the response") end' <<<"$out" 2>&1) \
    || die "malformed RPC response: ${err:-not JSON}"
  [ -z "$err" ] || die "RPC error: $err"
  jq -r '.results[] | [.Name, .Version] | map(tostring | gsub("[[:cntrl:]]"; "")) | join("\t")' <<<"$out" >> "$tmp/idx" \
    || die "malformed RPC response (could not read results)"
done
while IFS=$'\t' read -r n v; do idx[$n]=$v; done < "$tmp/idx"

# foreign packages: what the history says, and what the real AUR says about those Atoll does not have
declare -A hist foreign asked inaur is_local
while read -r k n; do
  [[ $k =~ ^(aur|local)$ && -n $n ]] && [ -z "${hist[$n]:-}" ] && hist[$n]=$k
done <<<"${AURCK_SEEN:-}"
while read -r n; do [ -n "$n" ] && foreign[$n]=1; done < <(pacman -Qmq 2>/dev/null)
ask=()
for n in "${names[@]}"; do
  [ -n "${foreign[$n]:-}" ] && [ -z "${src[$n]:-}" ] && [ -z "${idx[$n]:-}" ] && ask+=("$n")
done
AUR_URL="${AURCK_AUR_URL:-https://aur.archlinux.org}"; AUR_URL="${AUR_URL%/}"
if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  for ((off = 0; off < ${#ask[@]}; off += RPC_CHUNK)); do
    chunk=("${ask[@]:off:RPC_CHUNK}")
    args=(); for n in "${chunk[@]}"; do args+=(--data-urlencode "arg[]=$n"); done
    # no usable answer (also an RPC error with empty results): these stay "not recognised"
    out=$(curl -gfsS -m 20 -G "$AUR_URL/rpc" -d v=5 -d type=info "${args[@]}") \
      && found=$(jq -r 'if .type == "multiinfo" and (.results | type) == "array" then .results[].Name else error("bad") end' <<<"$out" 2>/dev/null) \
      || { echo "warning: the AUR did not answer; local packages cannot be recognised" >&2; break; }
    for n in "${chunk[@]}"; do asked[$n]=1; done
    while read -r n; do [ -n "$n" ] && inaur[$n]=1; done <<<"$found"
  done
fi

: > "$tmp/check"; new_local=()
for n in "${names[@]}"; do
  if [ -n "${asked[$n]:-}" ] && [ -z "${inaur[$n]:-}" ] && [ "${hist[$n]:-}" != aur ]; then
    is_local[$n]=1
    # a package you set a directory for is known to be your own: recorded, not reported
    [ -n "${hist[$n]:-}" ] || grep -qxF -- "$n" <<<"${AURCK_OWN:-}" || new_local+=("$n")
  else
    printf '%s\n' "$n" >> "$tmp/check"
  fi
  # the first kind recorded for a name stays (the caller keeps the older line)
  if [ "${AURCK_SEEN_FD:-0}" = 1 ] && [ -n "${foreign[$n]:-}" ] && [ -z "${src[$n]:-}" ]; then
    if [ -n "${is_local[$n]:-}" ]; then echo "local $n" >&3
    elif [ -n "${idx[$n]:-}${inaur[$n]:-}" ]; then echo "aur $n" >&3; fi
  fi
done
[ "${#new_local[@]}" -eq 0 ] || echo "warning: new local packages (not in the AUR, not checked): ${new_local[*]}"

# VAUR: its RPC lists only safe packages; the rest is asked one by one (unsafe, held or not there)
declare -A vaur=() newest=() vst=() vwhy=() pbase=()
# the names each check looks at
: > "$tmp/check-atoll"; : > "$tmp/check-vaur"; : > "$tmp/check-scan"
while read -r n; do
  [ -n "${noatoll[$n]:-}" ] || printf '%s\n' "$n" >> "$tmp/check-atoll"
  [ -n "${novaur[$n]:-}" ] || printf '%s\n' "$n" >> "$tmp/check-vaur"
  [ -n "${noscan[$n]:-}" ] || printf '%s\n' "$n" >> "$tmp/check-scan"
done < "$tmp/check"

# $1 = base URL, $2 = output file: "name<TAB>version" of the names in $tmp/check-vaur
rpc_versions() {
  local off n out list args
  mapfile -t list < "$tmp/check-vaur"
  : > "$2"
  for ((off = 0; off < ${#list[@]}; off += RPC_CHUNK)); do
    args=(); for n in "${list[@]:off:RPC_CHUNK}"; do args+=(--data-urlencode "arg[]=$n"); done
    out=$(curl -gfsS -m 20 -G "$1/rpc" -d v=5 -d type=info "${args[@]}") || return 1
    jq -r 'if (.results | type) == "array" and .type != "error" then .results[] | [.Name, .Version, (.PackageBase // .Name)] | map(tostring | gsub("[[:cntrl:]]"; "")) | join("\t") else error("bad") end' \
      <<<"$out" >> "$2" 2>/dev/null || return 1
  done
}
# VAUR regenerates .SRCINFO, so a stale one in the AUR gives two version strings for one recipe.
recipe_files() { # url dir [clone options] -> the files of the recipe without .SRCINFO
  local url=$1 d=$2 list
  shift 2
  rm -rf -- "$d"
  GIT_TERMINAL_PROMPT=0 timeout 60 git clone -q --bare "$@" -- "$url" "$d" </dev/null >/dev/null 2>&1 || return 1
  list=$(git --git-dir="$d" ls-tree -r HEAD 2>/dev/null) || return 1
  grep -q $'\tPKGBUILD$' <<<"$list" || return 1
  grep -v $'\t\\.SRCINFO$' <<<"$list"
}
# 0 = VAUR and the AUR hold the same files. Anything that cannot be checked = 1.
same_recipe() { # pkgbase
  local a b
  [[ $1 =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]] && command -v git >/dev/null 2>&1 || return 1
  # no --depth for VAUR: its git server (dumb HTTP) cannot make shallow clones
  a=$(recipe_files "$VAUR_URL/$1.git" "$tmp/recipe-vaur") || return 1
  b=$(recipe_files "$AUR_URL/$1.git" "$tmp/recipe-aur" --depth 1) || return 1
  [ "$a" = "$b" ]
}
if [ "$VAUR_ON" = 1 ]; then
  rpc_versions "$VAUR_URL" "$tmp/vaur" || die "VAUR request failed ($VAUR_URL/rpc)"
  rpc_versions "$AUR_URL" "$tmp/newest" || die "AUR request failed ($AUR_URL/rpc), cannot compare with VAUR"
  while IFS=$'\t' read -r n v pb; do vaur[$n]=$v; pbase[$n]=$pb; done < "$tmp/vaur"
  while IFS=$'\t' read -r n v _; do newest[$n]=$v; done < "$tmp/newest"
  while read -r n; do
    if [ -n "${vaur[$n]:-}" ]; then
      vst[$n]=ok
      [ -z "${newest[$n]:-}" ] || [ "${newest[$n]}" = "${vaur[$n]}" ] || same_recipe "${pbase[$n]}" || { vst[$n]=behind; vwhy[$n]="VAUR has ${vaur[$n]}, AUR has ${newest[$n]} (not reviewed yet)"; }
      continue
    fi
    out=$(curl -gsS -m 20 -w '\n%{http_code}' "$VAUR_URL/api/packages/$n") || die "VAUR request failed ($n)"
    code=${out##*$'\n'}; out=${out%$'\n'*}
    case $code in
      200)
        st=$(jq -r '.Status // ""' <<<"$out" 2>/dev/null)
        case $st in unsafe|held) ;; *) die "unexpected VAUR status for $n: '$st'" ;; esac
        vst[$n]=$st
        vwhy[$n]=$(jq -r '"VAUR \(.Status), score \(.Score // "?")/10" + ((.Findings[0]? // "") | if . == "" then "" else ": " + .[0:120] end) | gsub("[[:cntrl:]]"; " ")' <<<"$out" 2>/dev/null) ;;
      404)
        jq -e '.error == "Package not found"' <<<"$out" >/dev/null 2>&1 || die "unexpected VAUR answer for $n (HTTP 404)"
        vst[$n]=missing; vwhy[$n]="not in VAUR" ;;
      *) die "VAUR request failed for $n (HTTP $code)" ;;
    esac
  done < "$tmp/check-vaur"
fi

git_pid=""; : > "$tmp/srv"
if [ "$ATOLL_ON" != 0 ]; then
# 2) is the repository served (at least one ref): start now, in the background
setsid xargs -a "$tmp/check-atoll" -P "$JOBS" -I{} bash -c '
  refs=$(timeout "$GIT_TIMEOUT" git ls-remote "$BASE/$1.git" 2>/dev/null < /dev/null) \
    && [ -n "$refs" ] && echo "$1 1" || echo "$1 0"' _ {} > "$tmp/srv" &
git_pid=$!
bg_pids+=("$git_pid")
fi

# the files of a local recipe that the scan needs -> one name per line, read from the PKGBUILD without running it.
# 1 = cannot tell (a name built from variables, or code that can reach other files of the folder): scan them all.
local_recipe_files() { # directory
  local code list s f
  code=$(sed -E 's/(^|[[:space:]])#.*//' "$1/PKGBUILD") || return 1
  ! grep -qE 'startdir|BASH_SOURCE|\.\./|cd +\.\.|(^|[^A-Za-z0-9_])eval([^A-Za-z0-9_]|$)|source(_[a-z0-9_]+)?\[|(^|[;&|{(])[[:space:]]*(\.|source)[[:space:]]' <<<"$code" || return 1
  # the words of source=( ... ) and source_<arch>+=( ... ), and the value of changelog=
  list=$(awk '
    /^[[:space:]]*source(_[a-z0-9_]+)?\+?=/ { if (!sub(/^[^=]*=\(/, "")) exit 1; a = 1 }
    a { e = index($0, ")"); print e ? substr($0, 1, e - 1) : $0; if (e) a = 0; next }
    sub(/^[[:space:]]*changelog=/, "")' <<<"$code") || return 1
  printf 'PKGBUILD\n'
  for f in "$1"/*.install; do [ ! -f "$f" ] || printf '%s\n' "${f##*/}"; done
  while read -r s; do
    s=${s//[\"\']/}; s=${s#*::}
    [ -n "$s" ] || continue
    # downloaded, not a file of the folder
    [[ $s == *://* || $s =~ ^(git|svn|hg|bzr|fossil)\+ || $s =~ ^\$\{?url\}?([./]|$) ]] && continue
    [[ $s =~ ^[A-Za-z0-9_+][A-Za-z0-9@._+-]*$ ]] || return 1
    printf '%s\n' "$s"
  done < <(tr -s '[:space:]' '\n' <<<"$list")
}

# 4) aur-scan security scan of the SAME list (all packages at once, in the background)
scan_pid=""; local_pid=""
if [ "$SCAN_ON" != 0 ]; then
  if command -v "$SCAN_BIN" >/dev/null 2>&1; then
    mkdir -p "$tmp/scan"
    setsid xargs -a "$tmp/check-scan" -P "$SCAN_JOBS" -I{} bash -c '
      timeout "$SCAN_TIMEOUT" "$SCAN_BIN" check --no-deps --no-confirm \
        --fail-on "$SCAN_FAIL_ON" "$1" > "$tmp/scan/$1.out" 2>&1 < /dev/null
      echo "$?" > "$tmp/scan/$1.rc"' _ {} &
    scan_pid=$!
    bg_pids+=("$scan_pid")
    # local packages with a directory: scan the recipe files there, as the auto-build copies them. A README or a test
    # script next to the PKGBUILD is not part of the recipe, and its examples would count as findings.
    : > "$tmp/check-local"
    while read -r n d; do
      [ -n "$n" ] && [ -n "${is_local[$n]:-}" ] && [ -z "${noscan[$n]:-}" ] && [ -r "$d/PKGBUILD" ] || continue
      mkdir -p "$tmp/local/$n" || continue
      if files=$(local_recipe_files "$d"); then
        while read -r f; do
          [ ! -f "$d/$f" ] || cp -t "$tmp/local/$n" -- "$d/$f" || continue 2
        done <<<"$files"
      else
        find "$d" -maxdepth 1 -type f -size -257k ! -name '.*' ! -name '*.pkg.tar*' -exec cp -t "$tmp/local/$n" -- {} + || continue
      fi
      printf '%s\n' "$n" >> "$tmp/check-local"
    done <<<"${AURCK_DIRS:-}"
    setsid xargs -a "$tmp/check-local" -P "$SCAN_JOBS" -I{} bash -c '
      timeout "$SCAN_TIMEOUT" "$SCAN_BIN" check --no-deps --no-confirm \
        --fail-on "$SCAN_FAIL_ON" --local "$tmp/local/$1" > "$tmp/scan/$1.out" 2>&1 < /dev/null
      echo "$?" > "$tmp/scan/$1.rc"' _ {} &
    local_pid=$!
    bg_pids+=("$local_pid")
  else
    echo "warning: '$SCAN_BIN' not found; security scan skipped (AURCK_SCAN=0 silences this)" >&2
    SCAN_ON=0
  fi
fi

[ -n "$git_pid" ] && wait "$git_pid"
while read -r n s; do srv[$n]=$s; done < "$tmp/srv"
[ -n "$scan_pid" ] && wait "$scan_pid"
[ -n "$local_pid" ] && wait "$local_pid"
bg_pids=()

# 3) results: one table row per package, problems first
src_short=${CHAOTIC_REPO%%-*}
wn=7; wf=${#src_short}; [ "$wf" -lt 4 ] && wf=4; wa=10
for n in "${names[@]}"; do [ "${#n}" -gt "$wn" ] && wn=${#n}; done

bad=0; n_diff=0; n_local=0; n_unscanned=0; scan_failed=(); net_failed=(); local_failed=(); rows=()
for n in "${names[@]}"; do
  note=""
  [ -z "${inst[$n]}" ] && add_note "(not installed)"

  if [ -n "${src[$n]:-}" ]; then frm=$src_short
  elif [ -z "${inst[$n]}" ]; then frm="-"
  else frm=aur; fi

  prob=0
  gone=0
  [ -n "${asked[$n]:-}" ] && [ -z "${inaur[$n]:-}" ] && [ "${hist[$n]:-}" = aur ] && gone=1
  if [ "${hist[$n]:-}" = local ] && [ -n "${foreign[$n]:-}" ] && [ -n "${idx[$n]:-}${inaur[$n]:-}" ]; then
    at_c=$C_BAD; at_t="taken"; at_v=${#at_t}; prob=1
    add_note "(was local, now in the AUR: do not update blindly; if it is yours, add it to 'Packages not to check')"
  elif [ -n "${is_local[$n]:-}" ]; then
    frm=local; at_c=$C_DIM; at_t="-"; at_v=1; n_local=$((n_local + 1))
  elif { [ "$ATOLL_ON" = 0 ] || [ -n "${noatoll[$n]:-}" ]; } && [ "$gone" = 0 ]; then
    at_c=$C_DIM; at_t="-"; [ "$ATOLL_ON" = 0 ] || at_t="skip"; at_v=${#at_t}
  elif [ -z "${idx[$n]:-}" ]; then
    at_c=$C_BAD; at_t="missing"; at_v=${#at_t}; prob=1
    [ "$gone" = 0 ] || add_note "(was in the AUR, now gone: removed or renamed)"
    pacman -Si -- "$n" &>/dev/null && add_note "(in pacman repos, not AUR)"
  elif [ "${srv[$n]:-0}" != 1 ]; then
    at_c=$C_BAD; at_t="no content"; at_v=${#at_t}; prob=1
    add_note "-> $BASE/package/$n"
  elif [ "$VERBOSE" != 0 ] && [ -n "${inst[$n]}" ] && [ "${idx[$n]}" != "${inst[$n]}" ]; then
    at_c=$C_WARN; at_t="≠ ver"; at_v=5; n_diff=$((n_diff + 1))
    add_note "installed ${inst[$n]}, Atoll ${idx[$n]}"
  else
    at_c=$C_OK; at_t="ok"; at_v=${#at_t}
  fi

  vt="-"; vc=$C_DIM
  [ -z "${novaur[$n]:-}" ] || [ -n "${is_local[$n]:-}" ] || vt="skip"
  if [ -n "${vst[$n]:-}" ]; then
    vt=${vst[$n]}; vc=$C_OK
    if [ "$vt" = behind ] && [ "${AURCK_VAUR_BEHIND_OK:-0}" = 1 ] && [ -z "${src[$n]:-}" ]; then
      # AUR packages come from VAUR (its reviewed version), so a newer unreviewed one in the AUR is no problem.
      # chaotic-aur packages do not come from VAUR: for them behind stays a problem.
      vc=$C_WARN; add_note "(${vwhy[$n]}; VAUR's version is used)"
    elif [ "$vt" != ok ]; then vc=$C_BAD; prob=1; add_note "(${vwhy[$n]})"
    fi
  fi

  sc_t="-"; sc_c=""; sc_bad=0; sc_net=0; sc_local=0
  if [ "$SCAN_ON" != 0 ] && [ -n "${noscan[$n]:-}" ] && [ -z "${is_local[$n]:-}" ]; then
    sc_t="skip"; sc_c=$C_DIM
  elif [ "$SCAN_ON" != 0 ] && [ -z "${is_local[$n]:-}" ]; then
    rc=$(cat "$tmp/scan/$n.rc" 2>/dev/null); rc=${rc:-?}
    case $rc in
      0)   sc_t="ok"; sc_c=$C_OK ;;
      124) sc_t="TIMEOUT"; sc_c=$C_BAD; sc_bad=1; scan_failed+=("$n") ;;
      *)
        # the scanner could not reach AUR: not a finding about the package, so keep it apart
        # (the report quotes the PKGBUILD: with a finding in it, those words say nothing about the network)
        if grep -qiE 'network error|error sending request' "$tmp/scan/$n.out" 2>/dev/null &&
           ! grep -qE '\[(CRITICAL|HIGH|MEDIUM|LOW)\]' "$tmp/scan/$n.out"; then
          sc_t="no net"; sc_c=$C_WARN; sc_net=1; net_failed+=("$n")
        else
          sc_t="FAIL($rc)"; sc_c=$C_BAD; sc_bad=1; scan_failed+=("$n")
        fi ;;
    esac
  fi

  # a local package: shown and reported, but it never holds back the AUR updates
  if [ "$SCAN_ON" != 0 ] && [ -n "${is_local[$n]:-}" ]; then
    if [ -n "${noscan[$n]:-}" ]; then
      sc_t="skip"; sc_c=$C_DIM
    elif rc=$(cat "$tmp/scan/$n.rc" 2>/dev/null); then
      if [ "$rc" = 0 ]; then sc_t="ok"; sc_c=$C_OK
      elif [ "$rc" = 124 ]; then sc_t="TIMEOUT"; sc_c=$C_WARN; sc_local=1
      elif ! grep -qF "unexpected argument '--local'" "$tmp/scan/$n.out" 2>/dev/null; then
        sc_t="FAIL($rc)"; sc_c=$C_WARN; sc_local=1; local_failed+=("$n")
      fi
    fi
  fi

  [ "$sc_bad" -eq 1 ] && prob=1
  if [ "$prob" -eq 1 ]; then
    bad=$((bad + 1)); mc=$C_BAD; mark="✘"; nc=$C_BAD; prio=0
  elif [ "$sc_net" -eq 1 ]; then
    n_unscanned=$((n_unscanned + 1)); mc=$C_WARN; mark="?"; nc=""; prio=1
  elif [ "$sc_local" -eq 1 ]; then
    mc=$C_WARN; mark="!"; nc=""; prio=1
  else
    mc=$C_OK; mark="✔"; nc=""; prio=2
  fi

  line=" ${mc}${mark}${C_OFF} $(padn "${nc}${n}${C_OFF}" "$wn" "${#n}")"
  line+="  $(padn "$frm" "$wf" "${#frm}")"
  [ "$ATOLL_ON" = 0 ] || line+="  $(padn "${at_c}${at_t}${C_OFF}" "$wa" "$at_v")"
  [ "$VAUR_ON" = 0 ] || line+="  $(padn "${vc}${vt}${C_OFF}" 7 "${#vt}")"
  if [ "$SCAN_ON" != 0 ]; then
    if [ -n "$note" ]; then
      line+="  $(padn "${sc_c}${sc_t}${C_OFF}" 9 "${#sc_t}")"
    else
      line+="  ${sc_c}${sc_t}${C_OFF}"
    fi
  fi
  [ -n "$note" ] && line+="  ${C_DIM}${note}${C_OFF}"
  rows+=("${prio}${n}"$'\t'"$line")
done

# header, then problems first, each group alphabetical
hdr=$(printf '   %-*s  %-*s' "$wn" PACKAGE "$wf" FROM)
[ "$ATOLL_ON" = 0 ] || hdr+=$(printf '  %-*s' "$wa" ATOLL)
[ "$VAUR_ON" = 0 ] || hdr+="  VAUR   "
[ "$SCAN_ON" != 0 ] && hdr+="  SCAN"
printf '%s%s%s\n' "$C_DIM" "$hdr" "$C_OFF"
printf '%s\n' "${rows[@]}" | sort -t $'\t' -k1,1 | cut -f2-

# aur-scan could not reach AUR: say it once, not once per package
if [ "${#net_failed[@]}" -gt 0 ]; then
  host=$(grep -ohE 'https?://[A-Za-z0-9.:-]+' "$tmp/scan/${net_failed[0]}.out" 2>/dev/null | head -1)
  host=${host#*://}; host=${host:-AUR}
  [ "${#net_failed[@]}" -eq 1 ] && pl="package" || pl="packages"
  printf '\n%saur-scan: cannot reach %s - %d %s not scanned%s\n' \
    "$C_WARN" "$host" "${#net_failed[@]}" "$pl" "$C_OFF"
  printf '%s  retry later, or AURCK_SCAN=0 to skip the scan%s\n' "$C_DIM" "$C_OFF"
fi

# aur-scan output for packages that did not pass
for n in ${scan_failed[@]+"${scan_failed[@]}"}; do
  printf '\n%s--- aur-scan: %s ---%s\n' "$C_BAD" "$n" "$C_OFF"
  LC_ALL=C tr -d '\000-\010\013-\037\177' < "$tmp/scan/$n.out" 2>/dev/null |
    LC_ALL=C sed -E 's/\xc2[\x80-\x9f]//g; s/^/  /' | colorize
done

# the marker differs from "--- aur-scan: ": that one makes aau skip the AUR updates (aurck_verdict)
for n in ${local_failed[@]+"${local_failed[@]}"}; do
  printf '\n%s--- local scan: %s ---%s\n' "$C_WARN" "$n" "$C_OFF"
  LC_ALL=C tr -d '\000-\010\013-\037\177' < "$tmp/scan/$n.out" 2>/dev/null |
    LC_ALL=C sed -E 's/\xc2[\x80-\x9f]//g; s/^/  /' | colorize
done

# footer
total=${#names[@]}
[ "$total" -eq 1 ] && foot="1 package" || foot="$total packages"
[ "$n_chaotic" -gt 0 ] && foot+=" ($n_chaotic chaotic)"
foot+=" · $((total - bad - n_unscanned - n_local)) OK · "
if [ "$bad" -eq 0 ]; then
  foot+="0 problems"
else
  [ "$bad" -eq 1 ] && pw="problem" || pw="problems"
  foot+="${C_BAD}${bad} ${pw}${C_OFF}"
fi
[ "$n_diff" -gt 0 ] && foot+=" · $n_diff differ from Atoll"
[ "$n_local" -gt 0 ] && foot+=" · $n_local local"
if [ "$SCAN_ON" != 0 ]; then
  foot+=" · aur-scan ×$SCAN_JOBS"
  [ "${#net_failed[@]}" -gt 0 ] && foot+=" (${C_WARN}${#net_failed[@]} not scanned${C_OFF})"
else
  foot+=" · aur-scan off"
fi
[ "$ATOLL_ON" = 0 ] && foot+=" · atoll off"
foot+=" · ${SECONDS}s"
printf '\n%s\n' "$foot"
[ "$bad" -eq 0 ] || exit 1
[ "$n_unscanned" -eq 0 ] || exit 3
exit 0
AURCKEOF

# ---- the parts around the check, shared by aau and aau-root (aau-config does not need them)

aurck_ignore_value() { local i; i=$(idx_of ck.ignore); [ "$i" -ge 0 ] && printf '%s' "${V[i]}"; return 0; }

# yes/no item of the config -> 1/0 for the AUR check (missing item = on; aur.enable also needs aur.master)
aurck_flag() { local i; [ "$1" = aur.enable ] && [ "$(aur_master)" = no ] && { echo 0; return; }; i=$(idx_of "$1"); if [ "$i" -ge 0 ]; then mode_val "$i"; [ "$MV" = no ] && { echo 0; return; }; fi; echo 1; }

# is there anything for the check to look at? (AUR and chaotic-aur both off = no)
aurck_wanted() { [ "$(aurck_flag aur.enable)" = 1 ] || [ "$(aurck_flag ck.chaotic)" = 1 ]; }

# the first tool the check needs and cannot find (empty = all there)
aurck_missing() {
  local t need="curl jq git"
  [ "$(aurck_flag ck.atoll)" = 0 ] && need=""
  [ -z "$need" ] && [ "$(aurck_flag ck.vaur)" = 1 ] && need="curl jq"
  for t in $need; do
    command -v "$t" >/dev/null 2>&1 || { printf '%s' "$t"; return 0; }
  done
  return 0
}

# history of foreign packages ("aur NAME" / "local NAME"). The service writes the world-readable shared
# file; manual runs read it and keep their own additions in the user's state directory.
AUR_SEEN_SHARED="${AAU_AUR_SEEN:-/var/lib/aau-aur-seen}"
aur_seen_file() { if [ "$(id -u)" = 0 ]; then echo "$AUR_SEEN_SHARED"; else echo "$(state_dir)/aur-seen"; fi; }
aur_seen_read() {
  cat -- "$AUR_SEEN_SHARED" 2>/dev/null
  [ "$(id -u)" = 0 ] || cat -- "$(state_dir)/aur-seen" 2>/dev/null
  return 0
}
# add the valid lines of file $1; a name that is already recorded keeps its first kind
aur_seen_add() {
  local f t
  [ -s "$1" ] || return 0
  f=$(aur_seen_file)
  mkdir -p -- "${f%/*}" 2>/dev/null && t=$(mktemp "$f.XXXXXX" 2>/dev/null) || return 0
  { cat -- "$f" 2>/dev/null; LC_ALL=C grep -aE '^(aur|local) [A-Za-z0-9@_+][A-Za-z0-9@._+-]*$' "$1"; } |
    awk '!s[$2]++' > "$t" && chmod 644 -- "$t" && mv -f -- "$t" "$f" || rm -f -- "$t"
  return 0
}

# the check as the normal user; the ignore list and switches come from the root-owned config.
# As root (service, sudo aau) it runs in a fresh empty HOME with a clean environment: none of your
# dotfiles (~/.gitconfig, ~/.curlrc, ...) can bend it, and it works under ProtectHome=yes.
run_aurck() {
  local ig sc at ch au vr home rc seen own dirs new behind_ok=0
  ! ab_vaur || behind_ok=1
  ig=$(aurck_ignore_value); sc=$(aurck_flag ck.scan); at=$(aurck_flag ck.atoll); ch=$(aurck_flag ck.chaotic); au=$(aurck_flag aur.enable); vr=$(aurck_flag ck.vaur)
  ch=${check_chaotic:-$ch}; au=${check_aur:-$au}
  seen=$(aur_seen_read)
  dirs=$(awk '$1 !~ /^#/ && NF > 1' "${AAU_LOCAL_CONF:-/etc/aau/local-packages}" 2>/dev/null)   # aau --local-add
  own=$(awk '{ print $1 }' <<<"$dirs")
  new=$(mktemp) || return 2   # ours, not in the user's HOME: the check only gets it as fd 3
  if [ "$(id -u)" = 0 ] && [ -n "$RUSER" ]; then
    home=$(mktemp -d) || { rm -f -- "$new"; return 2; }
    chown -- "$RUSER:" "$home" && chmod 700 -- "$home" || { rm -rf -- "$home" "$new"; return 2; }
    runuser -u "$RUSER" -- setsid -w env -i PATH="$PATH" HOME="$home" USER="$RUSER" LOGNAME="$RUSER" \
      AAU_AURCK_IGNORE="$ig" ATOLL_IGNORE=/dev/null AURCK_SCAN="$sc" AURCK_ATOLL="$at" AURCK_VAUR="$vr" AURCK_VAUR_BEHIND_OK="$behind_ok" ATOLL_CHAOTIC="$ch" AURCK_AUR="$au" \
      AURCK_SEEN="$seen" AURCK_OWN="$own" AURCK_DIRS="$dirs" AURCK_SEEN_FD=1 \
      AURCK_COLOR="${AURCK_COLOR:-}" ATOLL_CHAOTIC_REPO="${ATOLL_CHAOTIC_REPO:-chaotic-aur}" bash -c "$AURCK_SH" aurck "$@" 3>"$new"
    rc=$?
    aur_seen_add "$new"
    rm -rf -- "$home" "$new"
    return $rc
  fi
  as_user env AAU_AURCK_IGNORE="$ig" ATOLL_IGNORE=/dev/null AURCK_SCAN="$sc" AURCK_ATOLL="$at" AURCK_VAUR="$vr" AURCK_VAUR_BEHIND_OK="$behind_ok" ATOLL_CHAOTIC="$ch" AURCK_AUR="$au" \
    AURCK_SEEN="$seen" AURCK_OWN="$own" AURCK_DIRS="$dirs" AURCK_SEEN_FD=1 AURCK_COLOR="${AURCK_COLOR:-}" bash -c "$AURCK_SH" aurck "$@" 3>"$new"
  rc=$?
  aur_seen_add "$new"
  rm -f -- "$new"
  return $rc
}

# the check's table for the raw block of the run log: like news_clean, but its colors (ESC [ n;n m) survive.
# \034 marks a color while the control characters are removed; a \034 that came with the text is dropped first.
aurck_clean() {
  LC_ALL=C tr -d '\034' | LC_ALL=C sed -E 's/\x1b\[([0-9;]*)m/\x1c\1m/g' | LC_ALL=C tr -d '\000-\010\013-\033\035-\037\177' |
    strip_c1 | sed -E 's/\[([A-Za-z](\/[A-Za-z])+)\]/(\1)/g' | LC_ALL=C sed -E 's/\x1c/\x1b[/g'
}

# run the check and judge it. Sets AURCK_RC, AURCK_OUT (colors kept), AURCK_BAD (names that failed) and
# AURCK_HOLD (what held_back must hold back: names, "*" = every chaotic-aur package, "" = nothing).
# Returns 0 = check passed.
aurck_verdict() {
  AURCK_OUT=$(run_aurck 2>&1); AURCK_RC=$?
  AURCK_BAD=""; AURCK_HOLD=""; AURCK_INFRA=0
  # warnings of a passing check (for example "aur-scan not found, scan skipped") must not vanish
  AURCK_WARN=$(printf '%s\n' "$AURCK_OUT" | sed 's/\x1b\[[0-9;]*m//g' | grep -a '^warning:' | head -n 3 | paste -sd';' -)
  [ "$AURCK_RC" = 0 ] && return 0
  AURCK_BAD=$(printf '%s\n' "$AURCK_OUT" | sed 's/\x1b\[[0-9;]*m//g' | grep -aE '^ (✘|\?) ' | awk '{print $2}' | grep -aE '^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$' | tr '\n' ' ')
  # exit 2/3 or no package named = the check itself failed (no verdict about any package): AURCK_INFRA=1
  if [ "$AURCK_RC" = 2 ] || [ "$AURCK_RC" = 3 ] || [ -z "${AURCK_BAD// }" ]; then AURCK_HOLD='*'; AURCK_INFRA=1; else AURCK_HOLD=$AURCK_BAD; fi
  # chaotic-aur not checked on purpose: a failed check must not hold all of it back
  [ "$AURCK_HOLD" = '*' ] && [ "$(aurck_flag ck.chaotic)" = 0 ] && { AURCK_HOLD=""; AURCK_INFRA=0; }
  return 1
}

# after a failed check: the pending AUR updates to keep back. $1 = the "name old -> new" lines.
# 0 = HOLD_AUR holds their names (may be empty: the problem is in a package with no update).
# 1 = all AUR updates have to wait: the check itself failed, or aur-scan found something.
# A pending package that depends on a kept one, or that a kept one depends on, is kept as well, and so is every
# package of the same pkgbase: paru would run the same PKGBUILD for it.
aurck_keep() {
  local n k changed=1 w info
  local -a pending=()
  local -A kept=() needs=() gives=() base=() badbase=()
  HOLD_AUR=""
  [ "${AURCK_INFRA:-1}" = 0 ] && [ -n "${AURCK_BAD// }" ] || return 1
  ! grep -aq -- '--- aur-scan: ' <<<"${AURCK_OUT:-}" || return 1
  for n in $AURCK_BAD; do badbase[$(ab_base_of "$n")]=1; done
  while read -r n _; do
    [[ $n =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]] || continue
    pending+=("$n")
    base[$n]=$(ab_base_of "$n")
    info=$(LC_ALL=C pacman -Qi -- "$n" 2>/dev/null)
    needs[$n]=" $(awk -F' : ' '/^Depends On/ { print $2 }' <<<"$info" | sed -E 's/[<>=][^ ]*//g') "
    gives[$n]="$n $(awk -F' : ' '/^Provides/ { print $2 }' <<<"$info" | sed -E 's/=[^ ]*//g; s/^None$//')"
    [[ " $AURCK_BAD " != *" $n "* && -z ${badbase[${base[$n]}]:-} ]] || kept[$n]=1
  done <<<"$1"
  while [ "$changed" = 1 ]; do
    changed=0
    for n in "${pending[@]}"; do
      [ -z "${kept[$n]:-}" ] || continue
      for k in "${!kept[@]}"; do
        [ "${base[$n]}" != "${base[$k]}" ] || kept[$n]=1
        for w in ${gives[$k]}; do [[ ${needs[$n]} != *" $w "* ]] || kept[$n]=1; done
        for w in ${gives[$n]}; do [[ ${needs[$k]} != *" $w "* ]] || kept[$n]=1; done
        [ -z "${kept[$n]:-}" ] || { changed=1; break; }
      done
    done
  done
  for n in "${pending[@]}"; do [ -z "${kept[$n]:-}" ] || HOLD_AUR+="${HOLD_AUR:+ }$n"; done
  return 0
}

# Run only the package sources that have updates in the current operation.
step_aurck() {
  local check_aur=$1 check_chaotic=$2 missing
  [ "${AAU_AURCK:-1}" != 0 ] || return 0
  if [ -t 2 ] && [ "${TERM:-}" != dumb ]; then local -x AURCK_COLOR=1; fi
  if [ "$(id -u)" = 0 ] && [ -z "$RUSER" ]; then
    AURCK_INFRA=1
    AURCK_BAD=""
    st warn "AUR check could not run: no normal user"
    cinfo "AUR check could not run without a normal user"
    return 1
  fi
  missing=$(aurck_missing)
  if [ -z "$missing" ]; then
    cinfo "AUR check (Atoll mirror, aur-scan) ..."
    if aurck_verdict; then
      [ -z "$AURCK_WARN" ] || st warn "AUR check: $AURCK_WARN"
      return 0
    fi
    # "failed" = no verdict; a verdict against some packages is not a failure of the check
    if [ "$AURCK_INFRA" = 1 ] || [ -z "${AURCK_BAD// }" ]; then
      st warn "AUR check failed (exit $AURCK_RC): ${AURCK_BAD:-see the log}"
      cinfo "AUR check failed (exit $AURCK_RC)"
    else
      st warn "AUR check found problems: ${AURCK_BAD% }"
      cinfo "AUR check found problems: ${AURCK_BAD% }"
    fi
    if [ -n "${AAU_RULES:-}" ]; then
      printf '\002'
      printf '%s\n' "$AURCK_OUT" | aurck_clean
      printf '\003'
    else
      printf '%s\n' "$AURCK_OUT"
    fi
  else
    AURCK_INFRA=1
    AURCK_BAD=""
    st warn "AUR check could not run: '$missing' is missing"
    cinfo "AUR check could not run ('$missing' missing)"
  fi
  return 1
}
