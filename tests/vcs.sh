# tests/vcs.sh - sourced by tests/run.sh: ab_hex_of "any", ab_vcs_verok
eq "hex any: digits only" "1234567" "$(ab_hex_of r100.g1234567-1 any)"
eq "hex without any: digits only after .g" "1234567" "$(ab_hex_of r100.g1234567-1)"
eq "hex without any: digits only after a plain dot" "" "$(ab_hex_of r100.1234567-1)"

save_fn ab_sync; save_fn ab_run
ab_sync() { return 0; }
ab_run() {
  case "$*" in
    *--printsrcinfo*) printf '%s\n' 'source = noctalia::git+https://github.com/noctalia-dev/noctalia.git#branch=main' ;;
    *'ls-remote https://github.com/noctalia-dev/noctalia.git refs/heads/main')
      printf '%s\trefs/heads/main\n' "$MOCK_NOCTALIA_HEAD" ;;
    *) return 1 ;;
  esac
}
MOCK_NOCTALIA_HEAD=e344d7085809530770e0abfa2e141aea895b93b5
rc_is "VCS: installed noctalia matches the upstream branch" 1 ab_vcs_state noctalia-git 1:5.8.0.r6672.ge344d7085-1 -1
eq "VCS: report why the package is current" "installed commit e344d7085 matches refs/heads/main at e344d7085809" "$AB_WHY"
rc_is "VCS: newer upstream even when AUR's static pkgver is older" 0 ab_vcs_state noctalia-git 1:5.8.0.r6669.g558209818-1 -1
unset MOCK_NOCTALIA_HEAD
restore_fn ab_sync; restore_fn ab_run

# the same revision count, another commit: the order of the hashes must not decide
vercmp() { [ "$1" = "$2" ] && echo 0 || echo -1; }
AB_UPHEAD=183c30d000000000000000000000000000000000
eq "vcs vercmp: other hash, same count" 1 "$(ab_vcs_vercmp 0.19.23.r15.g183c30d-1 0.19.23.r15.ge39f438-1)"
eq "vcs vercmp: lower count stays older" -1 "$(ab_vcs_vercmp 0.19.23.r14.g183c30d-1 0.19.23.r15.ge39f438-1)"
eq "vcs vercmp: not the checked commit" -1 "$(ab_vcs_vercmp 0.19.23.r15.gaaaaaaa-1 0.19.23.r15.ge39f438-1)"
eq "vcs vercmp: no revision count" -1 "$(ab_vcs_vercmp 0.19.23.g183c30d-1 0.19.23.ge39f438-1)"
AB_UPHEAD=""
eq "vcs vercmp: pinned source" -1 "$(ab_vcs_vercmp 0.19.23.r15.g183c30d-1 0.19.23.r15.ge39f438-1)"
unset -f vercmp

if command -v vercmp >/dev/null 2>&1; then
  pacman() { [ "$1" = -Q ] && echo "foo-git r100.abcdef1-1"; }
  AB_UPHEAD=1234567890abcdef1234567890abcdef12345678
  rc_is "verok: newer, digits-only hash = HEAD" 0 ab_vcs_verok foo-git r101.1234567-1
  rc_is "verok: not newer" 1 ab_vcs_verok foo-git r100.abcdef1-1
  case "$AB_WHY" in *"not newer"*) ok ;; *) bad "verok: reason for 'not newer'" "contains 'not newer'" "$AB_WHY" ;; esac
  AB_UPHEAD=ffffffffffffffffffffffffffffffffffffffff
  rc_is "verok: other HEAD" 1 ab_vcs_verok foo-git r101.1234567-1
  case "$AB_WHY" in *"upstream moved"*) ok ;; *) bad "verok: reason for other HEAD" "contains 'upstream moved'" "$AB_WHY" ;; esac
  AB_UPHEAD=""
  rc_is "verok: pinned source (no HEAD)" 0 ab_vcs_verok foo-git r101.1234567-1
  # rebuild against changed libraries: the installed version again is fine, an older one is not
  AB_UPHEAD=abcdef1234567890abcdef1234567890abcdef12
  AB_REBUILD=1
  rc_is "verok rebuild: same version, same HEAD" 0 ab_vcs_verok foo-git r100.abcdef1-1
  rc_is "verok rebuild: older version" 1 ab_vcs_verok foo-git r99.abcdef1-1
  case "$AB_WHY" in *"older than the installed"*) ok ;; *) bad "verok rebuild: reason for an older version" "contains 'older than the installed'" "$AB_WHY" ;; esac
  AB_REBUILD=0
  rc_is "verok: same version without the rebuild flag" 1 ab_vcs_verok foo-git r100.abcdef1-1
  AB_UPHEAD=""
  unset -f pacman
fi

# no baseline: the hint names the package and the explicit acceptance command
AB_STATE="$TMPD/state-empty"; mkdir -p "$AB_STATE"
ab_prepare nobase-pkg maint nobase-pkg-git >/dev/null 2>&1 || true
case "$AB_WHY" in *"aau --accept-aur nobase-pkg-git"*) ok ;; *) bad "ab_prepare: no-baseline hint names the acceptance command" "contains 'aau --accept-aur nobase-pkg-git'" "$AB_WHY" ;; esac
AB_STATE="$TMPD/state"

# ---- ab_handles: what the service's auto-build takes care of (so it is not "waiting for a manual run")
AAU_AB=1; AAU_AB_PKGS="foo bar-x baz-git"
rc_is "ab_handles: allowlisted package" 0 ab_handles foo
rc_is "ab_handles: allowlisted by glob" 0 ab_handles bar-x
rc_is "ab_handles: not on a list" 1 ab_handles other
rc_is "ab_handles: -git on the VCS list" 0 ab_handles baz-git
rc_is "ab_handles: -git only on the normal list is not handled" 1 ab_handles bar-git
rc_is "ab_handles: -svn is never handled" 1 ab_handles foo-svn
AAU_AB=0
rc_is "ab_handles: auto-build off" 1 ab_handles foo
unset AAU_AB AAU_AB_PKGS

# ---- every repository source of a -git package is git+https
for s in 'git://example.org/b' 'b::git+http://example.org/b' 'svn+https://example.org/b'; do
  ab_vcs_compare 1.0-1 1 "$(printf '\tsource = git+https://example.org/a\n\tsource = %s\n' "$s")"
  eq "ab_vcs_compare refuses a second source $s" "2 a repository source is not git+https" "$? $AB_WHY"
done

# ---- ab_prepare: a timeout or network error of aur-scan is "not now"; only a real finding is a security refusal
save_fn ab_sync; save_fn ab_run; save_fn ab_facts; save_fn ab_gate; save_fn ab_missing_deps; save_fn ab_home_reset
MOCK_MISS=""; MOCK_SCAN_CALLS=0
ab_missing_deps() { printf '%s' "$MOCK_MISS"; return 0; }
H0=0123456789abcdef0123456789abcdef01234567
PKGB_HOME="$TMPD/aab-home-written"   # stands for ~/.makepkg.conf written by the PKGBUILD
ab_home_reset() { rm -f -- "$PKGB_HOME"; }
ab_sync() { printf '%s\n' "$H0"; }
ab_facts() { return 0; }
ab_gate() { return 0; }
ab_run() {
  case "$*" in
    *aur-scan*)  MOCK_SCAN_CALLS=$((MOCK_SCAN_CALLS + 1)); [ ! -e "$PKGB_HOME" ] || MOCK_SCAN_DIRTY=1; printf '%s\n' "$MOCK_SCAN_OUT"; return "$MOCK_SCAN_RC" ;;
    *ls-remote*) printf '%s\tHEAD\n' "$H0" ;;
    *"log -1"*)  echo 1000 ;;
  esac
  return 0
}
AAU_AB_DAYS=0; AAU_AB_SCAN=1; AB_ISVCS=0
aur-scan() { :; }   # installed; the calls themselves go through the mocked ab_run
sc_case() { # label scan-rc scan-output want-rc want-refuse
  MOCK_SCAN_RC=$2; MOCK_SCAN_OUT=$3
  ab_prepare pkg maint pkg >/dev/null 2>&1; local rc=$?
  eq "ab_prepare $1: rc" "$4" "$rc"
  eq "ab_prepare $1: security refusal flag" "$5" "$AB_REFUSE"
}
sc_case "scan passes" 0 "" 0 0
sc_case "scan finds something" 1 "HIGH finding" 1 1
sc_case "scan timeout" 124 "" 1 0
sc_case "scan network error" 1 "Error: network error: error sending request for url" 1 0
sc_case "finding that quotes a network error" 1 "[HIGH] curl | sh  # network error" 1 1
# missing dependencies: without permission to install them aur-scan is not even started (and it is no security refusal)
MOCK_SCAN_RC=0; MOCK_SCAN_OUT=""; MOCK_MISS=$'libfoo>=2\nlibbar'; AAU_AB_DEPS=0; MOCK_SCAN_CALLS=0
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare missing deps (no permission): not now" 1 "$rc"
eq "ab_prepare missing deps (no permission): no security refusal" 0 "$AB_REFUSE"
eq "ab_prepare missing deps (no permission): aur-scan not run" 0 "$MOCK_SCAN_CALLS"
case "$AB_WHY" in *"missing dependencies: libbar libfoo"*) ok ;; *) bad "ab_prepare missing deps: reason lists the names" "libbar libfoo" "$AB_WHY" ;; esac
AAU_AB_DEPS=1; MOCK_SCAN_CALLS=0
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare missing deps (install allowed): goes on" 0 "$rc"
eq "ab_prepare missing deps (install allowed): aur-scan runs first" 1 "$MOCK_SCAN_CALLS"
AAU_AB_DEPS=0; MOCK_MISS=""; MOCK_SCAN_CALLS=0
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare no missing deps: goes on" 0 "$rc"
eq "ab_prepare no missing deps: aur-scan runs" 1 "$MOCK_SCAN_CALLS"
# what the PKGBUILD writes while it is read must be gone before the scan
MOCK_SCAN_DIRTY=0
ab_facts() { : > "$PKGB_HOME"; }
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare: aur-scan runs with an empty build home" "0 0" "$rc $MOCK_SCAN_DIRTY"
ab_facts() { return 0; }
# relaxed: no baseline needed and none compared; aur-scan still runs
AB_STATE="$TMPD/state-empty"; MOCK_GATE_CALLS=0
ab_gate() { MOCK_GATE_CALLS=$((MOCK_GATE_CALLS + 1)); echo "maintainer changed"; return 1; }
MOCK_SCAN_RC=0; MOCK_SCAN_OUT=""; MOCK_SCAN_CALLS=0; MOCK_MISS=""; AAU_AB_DEPS=0
AAU_AB_MODE=normal
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare normal without a baseline: not built" 1 "$rc"
AAU_AB_MODE=relaxed
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare relaxed without a baseline: goes on" 0 "$rc"
eq "ab_prepare relaxed: the baseline comparison is not run" 0 "$MOCK_GATE_CALLS"
eq "ab_prepare relaxed: aur-scan still runs" 1 "$MOCK_SCAN_CALLS"
MOCK_SCAN_RC=1; MOCK_SCAN_OUT="HIGH finding"
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare relaxed: an aur-scan finding still refuses" "1 1" "$rc $AB_REFUSE"
# strict: the recipe fingerprint must match the baseline (ab_facts is mocked)
AB_STATE="$TMPD/state-strict"; mkdir -p "$AB_STATE"; rm -f "$AB_STATE"/*
ab_gate() { return 0; }
ab_facts() { printf 'z:recipe-static-v1\np:PKGBUILD:%064d\n' "$MOCK_FACT"; }
MOCK_SCAN_RC=0; MOCK_SCAN_OUT=""; MOCK_FACT=1; AAU_AB_MODE=strict
printf 'c:abc\nm:alice\n' > "$AB_STATE/pkg"
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare strict: no recipe record yet: not now, no security refusal" "1 0" "$rc $AB_REFUSE"
case "$AB_WHY" in *"recipe record"*) ok ;; *) bad "ab_prepare strict: reason" "contains 'recipe record'" "$AB_WHY" ;; esac
printf 'c:abc\nm:alice\nz:recipe-static-v1\np:PKGBUILD:%064d\n' 1 > "$AB_STATE/pkg"
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare strict: the accepted recipe goes on" 0 "$rc"
MOCK_FACT=2
ab_prepare pkg maint pkg >/dev/null 2>&1; rc=$?
eq "ab_prepare strict: a changed recipe is a security refusal" "1 1" "$rc $AB_REFUSE"
case "$AB_WHY" in *"recipe files changed"*) ok ;; *) bad "ab_prepare strict: refusal reason" "contains 'recipe files changed'" "$AB_WHY" ;; esac
unset AAU_AB_MODE MOCK_FACT
# no aur-scan installed: not run, not a refusal, the build goes on
unset -f aur-scan
AAU_AB_MODE=relaxed; AB_STATE="$TMPD/state-empty"
command() { [ "${1:-} ${2:-}" != "-v aur-scan" ] || return 1; builtin command "$@"; }
MOCK_SCAN_CALLS=0; MOCK_SCAN_RC=1; MOCK_MISS=""
ab_prepare foo me foo >/dev/null 2>&1; rc=$?
eq "ab_prepare without aur-scan: goes on" "0 0 0" "$rc $AB_REFUSE $MOCK_SCAN_CALLS"
unset -f command; unset AAU_AB_MODE
AB_STATE="$TMPD/state"
restore_fn ab_missing_deps
unset MOCK_MISS MOCK_SCAN_CALLS AAU_AB_DEPS
restore_fn ab_sync; restore_fn ab_run; restore_fn ab_facts; restore_fn ab_gate; restore_fn ab_home_reset
unset AAU_AB_DAYS AAU_AB_SCAN AB_ISVCS MOCK_SCAN_RC MOCK_SCAN_OUT

# ---- cooldown of upstream: the newest commit that is old enough is built, not HEAD
(
  G="$TMPD/pin"; rm -rf "$G"; mkdir -p "$G/state" "$G/dir/src"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null
  # the upstream copy and the source mirror are bare: they must work when git does not discover bare repositories
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository GIT_CONFIG_VALUE_0=explicit
  git init -q -b main "$G/up"
  mk() { GIT_COMMITTER_DATE="@$(( $(date +%s) - $2 )) +0000" git -C "$G/up" commit -q --allow-empty -m "$1"; git -C "$G/up" rev-parse HEAD; }
  old=$(mk a 900000); mid=$(mk b 500000); new=$(mk c 10)
  ab_run() { "$@"; }
  pacman() { printf 'x-git %s\n' "$INST"; }
  AB_DIR="$G/dir"; AB_STATE="$G/state"; AB_UPURL="file://$G/up"; AB_UPREF=HEAD; AAU_AB_DAYS=3; AB_REBUILD=0; INST=""
  now=$(date +%s)
  run() { AB_UPHEAD=$new; ab_vcs_age x x-git; echo "$? $AB_PIN"; }
  r=$(run); printf '%s\n' "$r" > "$G/r1"
  printf '%s %s\n%s %s\n' "$old" $((now - 800000)) "$mid" $((now - 400000)) > "$G/state/.hist-x"
  run > "$G/r2"
  INST="r2.g${mid:0:12}-1"; run > "$G/r3"
  run >/dev/null; [ "${AB_READY:-0}" -ge $((now + 3 * 86400 - 60)) ] && echo later > "$G/ready"
  AB_REBUILD=1; run > "$G/r4"; AB_REBUILD=0
  INST="r1.g${old:0:12}-1"; run > "$G/r5"
  AB_UPDIR=x-git; AB_PIN=$mid; ab_pin_source "$G/dir/src" >/dev/null 2>&1
  git clone -q -s "$G/dir/src/x-git" "$G/wc"; git -C "$G/wc" rev-parse HEAD > "$G/r6"
  printf '%s\n' "$mid" > "$G/mid"
  AAU_AB_DAYS=0; run > "$G/r7"; printf '%s\n' "$new" > "$G/new"
)
M=$(cat "$TMPD/pin/mid")
eq "cooldown: nothing seen long enough ago" "1 " "$(cat "$TMPD/pin/r1")"
eq "cooldown: the newest ripe commit, not HEAD" "0 $M" "$(cat "$TMPD/pin/r2")"
eq "cooldown: never goes back behind the installed commit" "1 " "$(cat "$TMPD/pin/r3")"
eq "cooldown: younger commits say when they can be built" "later" "$(cat "$TMPD/pin/ready" 2>/dev/null)"
eq "cooldown: a rebuild uses the installed commit" "0 $M" "$(cat "$TMPD/pin/r4")"
eq "cooldown: an older installed commit is updated" "0 $M" "$(cat "$TMPD/pin/r5")"
eq "pin: a clone of the prepared source checks out the pinned commit" "$M" "$(cat "$TMPD/pin/r6")"
eq "no cooldown: the checked HEAD is pinned" "0 $(cat "$TMPD/pin/new")" "$(cat "$TMPD/pin/r7")"
eq "source directory: name::url" "x-git" "$(ab_src_dirname 'x-git::git+https://e.org/a.git')"
eq "source directory: from the URL" "a" "$(ab_src_dirname 'git+https://e.org/a.git#branch=main')"
unset M

# ---- status snapshot for the AUR tab
(
  STATE_DIR="$TMPD/snap"; rm -rf "$STATE_DIR"; mkdir -p "$STATE_DIR"
  pacman() { printf '%s 1.0-1\n' "${@: -1}"; }
  ab_base_of() { printf '%s' "$1"; }
  AB_ST=(); AB_CAND=(a-git b-git); ab_st a-git ok; ab_note "a-git: cooling down"; ab_st b-git ok; ab_snapshot
  AB_ST=(); ab_st a-git ok; ab_snapshot
  cut -f1,5,6 "$STATE_DIR/ab-status.tsv" > "$TMPD/snap.out"
)
(
  STATE_DIR="$TMPD/snap2"; mkdir -p "$STATE_DIR"
  pacman() { printf '%s 1.0-1\n' "${@: -1}"; }
  ab_base_of() { printf '%s' "$1"; }
  AB_ST=(); AB_CAND=(a-git); ab_note "a-git: cooling down"; AB_UNTIL[a-git]=123; ab_snapshot
  cut -f6,7 "$STATE_DIR/ab-status.tsv" > "$TMPD/snap2.out"
)
# ---- local packages in the auto-build (as in aurck), details file of the AUR tab
(
  STATE_DIR="$TMPD/loc"; AAU_STATE_DIR="$TMPD/loc"; AUR_SEEN_SHARED="$TMPD/loc/shared"; mkdir -p "$STATE_DIR"
  source src/aurck.sh; AUR_SEEN_SHARED="$TMPD/loc/shared"
  printf 'local taken\naur gone\n' > "$AUR_SEEN_SHARED"
  AB_ST=(); AB_CAND=(known mine other taken gone)
  ab_local_mark $'known\tknown\t1-1\tbob\ntaken\ttaken\t1-1\teve' other 1 "${AB_CAND[@]}" >/dev/null
  for n in "${AB_CAND[@]}"; do v=${AB_ST[$n]-}; printf '%s=%s ' "$n" "${v%%|*}"; done > "$TMPD/loc.kinds"
  printf '%s' "${!AB_TAKEN[@]}" > "$TMPD/loc.taken"
  aur_seen_read | grep -E ' (mine|known|other)$' | sort | j > "$TMPD/loc.hist"
  AAU_AB=1; AAU_AB_PKGS='mine known'
  { ab_handles mine; echo -n "$? "; ab_handles known; echo -n "$?"; } > "$TMPD/loc.handles"
  AB_ST=(); ab_local_mark "" "" 0 mine; printf '%s' "${AB_ST[mine]-none}" > "$TMPD/loc.noaur"
  pacman() { printf '%s 1.0-1\n' "${@: -1}"; }
  ab_base_of() { printf '%s' "$1"; }
  ab_run() { echo network >> "$TMPD/loc.net"; }
  AB_CAND=(mine); ab_snapshot
)
eq "local: kinds of the candidates" "known= mine=local other= taken=refused gone=note " "$(cat "$TMPD/loc.kinds")"
eq "local: a name taken in the AUR is held" taken "$(cat "$TMPD/loc.taken")"
eq "local: history" "aur known aur other local mine" "$(cat "$TMPD/loc.hist")"
eq "local: not waited for by the restart" "1 0" "$(cat "$TMPD/loc.handles")"
eq "local: nothing is decided when the AUR was not asked" none "$(cat "$TMPD/loc.noaur")"
eq "snapshot: details file of the AUR tab" 1 "$(grep -c 'package: *local' "$TMPD/loc/ab-mine.status")"
eq "snapshot: the details ask nothing on the network" no "$([ -e "$TMPD/loc.net" ] && echo yes || echo no)"

# ---- accept and retry mark the row of the AUR tab at once
(
  STATE_DIR="$TMPD/mark"; mkdir -p "$STATE_DIR"
  printf 'a\tbase\t1\t1-1\trefused\tmaintainer x -> y\t9\nb\tother\t1\t1-1\tok\t\n' > "$STATE_DIR/ab-status.tsv"
  chmod 640 "$STATE_DIR/ab-status.tsv"; : > "$STATE_DIR/ab-a.status"; : > "$STATE_DIR/ab-b.status"
  ab_status_mark base "recipe accepted"
)
eq "mark: only the rows of that base change" $'a\tbase\t1\t1-1\tnote\trecipe accepted\nb\tother\t1\t1-1\tok\t' \
   "$(cat "$TMPD/mark/ab-status.tsv")"
eq "mark: the file keeps its mode" 640 "$(stat -c %a "$TMPD/mark/ab-status.tsv")"
eq "mark: old details are dropped" "no yes" \
   "$([ -e "$TMPD/mark/ab-a.status" ] && echo yes || echo no) $([ -e "$TMPD/mark/ab-b.status" ] && echo yes || echo no)"

eq "snapshot: a cooldown keeps its end time" $'cooling down\t123' "$(cat "$TMPD/snap2.out")"
eq "snapshot: this round wins, an unchecked package keeps its line" $'a-git\tok\t\nb-git\tok\t' "$(cat "$TMPD/snap.out")"

# ---- the mode of a build: the strictest of the listed packages of one pkgbase
(
  pacman() { printf '%s 1.0-1\n' "${@: -1}"; }
  ab_base_of() { case "$1" in sp-a|sp-b) echo sp ;; *) echo "$1" ;; esac; }
  AAU_AB_PKGS="sp-a:relaxed sp-b:strict solo:relaxed plain"
  for n in sp-a sp-b solo plain; do ab_mode_set "$n"; printf '%s ' "$AAU_AB_MODE"; done > "$TMPD/modes"
)
eq "mode per package and per pkgbase" "strict strict relaxed normal " "$(cat "$TMPD/modes")"

# a paused build keeps the reason of the failure
save_state=${STATE_DIR:-}; STATE_DIR="$TMPD/failwhy"; mkdir -p "$STATE_DIR"
row() { printf 'x-git\tx-git\t1\t1-1\tnote\t%s\n' "$1" > "$STATE_DIR/ab-status.tsv"; ab_fail_why x-git; }
p="the last build failed less than 6 h ago"
eq "paused: nothing recorded" "$p" "$(ab_fail_why x-git)"
eq "paused: keeps the failure" "$p: build failed (log ab-x-git.log)" "$(row "build failed (log ab-x-git.log)")"
eq "paused: does not repeat itself" "$p: build failed, not installed: why" "$(row "$p: build failed, not installed: why")"
eq "paused: an unrelated note is dropped" "$p" "$(row "cooling down")"
STATE_DIR=$save_state; unset -f row
