# tests/pending.sh - sourced by tests/run.sh: orphans and pacnew in the service (no = silent, notify = remind)
AAU_STATUS="$TMPD/pst"
save_fn ask_yn; save_fn probe_root
ask_yn() { MOCK_ASKED=$((MOCK_ASKED + 1)); return 1; }
probe_root() { printf '%s' "$MOCK_PACNEW"; }
pacman() { case "${1:-}" in -Qdtq) printf '%s' "$MOCK_ORPH" ;; esac; return 0; }
pacdiff() { :; }
MOCK_ORPH=$'orph1\n'; MOCK_PACNEW=$'/etc/x.pacnew\n'; MOCK_ASKED=0

po() { # label AAU_AUTO AAU_ORPHANS want-status want-asked
  : > "$AAU_STATUS"; MOCK_ASKED=0
  AAU_AUTO=$2 AAU_ORPHANS=$3 step_orphans >/dev/null 2>&1
  eq "step_orphans $1: status" "$4" "$(st_get orphans)"
  eq "step_orphans $1: asked" "$5" "$MOCK_ASKED"
}
po "service no (silent)"      1 no     ""  0
po "service notify"           1 notify 1   0
po "service ask (stops)"      1 ask    1   1
po "manual no (unchanged)"    0 no     1   1

pp() { # label AAU_AUTO AAU_PACNEW want-status want-asked
  : > "$AAU_STATUS"; MOCK_ASKED=0
  AAU_AUTO=$2 AAU_PACNEW=$3 step_pacnew >/dev/null 2>&1
  eq "step_pacnew $1: status" "$4" "$(st_get pacnew)"
  eq "step_pacnew $1: asked" "$5" "$MOCK_ASKED"
}
pp "service no (silent)"      1 no     ""  0
pp "service notify"           1 notify 1   0
pp "service ask (stops)"      1 ask    1   1
pp "manual no (unchanged)"    0 no     1   1

: > "$AAU_STATUS"
AAU_ORPHANS=no AAU_PACNEW=no step_remind >/dev/null 2>&1
eq "step_remind: no is silent (orphans)" "" "$(st_get orphans)"
eq "step_remind: no is silent (pacnew)" "" "$(st_get pacnew)"
: > "$AAU_STATUS"
AAU_ORPHANS=notify AAU_PACNEW=notify step_remind >/dev/null 2>&1
eq "step_remind: notify reminds (orphans)" "1" "$(st_get orphans)"
eq "step_remind: notify reminds (pacnew)" "1" "$(st_get pacnew)"

unset -f pacman pacdiff
restore_fn ask_yn; restore_fn probe_root

# a failed Arch news check: warn goes on, stop asks (the service then stops), manual runs are unchanged
save_fn as_user; save_fn ask_yn
as_user() { case "$1" in mktemp) echo "$TMPD/newsdir" ;; python3) echo "URLError: offline"; return 11 ;; esac; }
ask_yn() { MOCK_ASKED=$((MOCK_ASKED + 1)); return 1; }

nf() { # label AAU_AUTO AAU_NEWS_FAIL want-rc want-asked want-status-warnings want-marker-lines
  local rc
  : > "$AAU_STATUS"; MOCK_ASKED=0
  AAU_AUTO=$2 AAU_NEWS_FAIL=$3 step_news > "$TMPD/news.out" 2>&1; rc=$?
  eq "step_news $1: rc" "$4" "$rc"
  eq "step_news $1: asked" "$5" "$MOCK_ASKED"
  eq "step_news $1: warnings in status" "$6" "$(st_all warn | grep -c .)"
  eq "step_news $1: warning markers in output" "$7" "$(grep -c '^==> WARNING:' "$TMPD/news.out")"
}
nf "service warn" 1 warn 0 0 1 0
nf "service stop" 1 stop 1 1 0 0
nf "manual run"   0 stop 0 0 0 1

restore_fn as_user; restore_fn ask_yn

# news set to skip: a failed check never stops the service, whatever au.newsfail says
save_fn as_user; save_fn ask_yn
as_user() { case "$1" in mktemp) echo "$TMPD/newsdir" ;; python3) echo "URLError: offline"; return 11 ;; esac; }
ask_yn() { MOCK_ASKED=$((MOCK_ASKED + 1)); return 1; }
: > "$AAU_STATUS"; MOCK_ASKED=0
AAU_AUTO=1 AAU_NEWS_FAIL=stop AAU_NEWS_MODE=skip step_news >/dev/null 2>&1; news_rc=$?
eq "step_news skip + stop: rc" 0 "$news_rc"
eq "step_news skip + stop: asked" 0 "$MOCK_ASKED"
eq "step_news skip + stop: warnings in status" 1 "$(st_all warn | grep -c .)"
restore_fn as_user; restore_fn ask_yn
