# tests/stopped.sh - sourced by tests/run.sh: a service run that stopped at a question, and the manual run after it
st_run() ( # auto part pending-update stop-at(none|services|pacman|failsu) packages-changed
  AAU_AUTO=$1; AAU_PART=$2; upd=$3; stop=$4; changed=${5:-0}
  AAU_HM=0; AAU_AUR_ON=0; AAU_FLATPAK=0; AAU_AURCK=1; AAU_ORPHANS=no; AAU_PACNEW=no
  AAU_STATE_DIR="$TMPD/st"; AAU_STATUS="$TMPD/st.status"; SVC_STATE="$TMPD/stsvc"
  : > "$AAU_STATUS"; : > "$TMPD/st.calls"
  call() { echo "$1" >> "$TMPD/st.calls"; }
  sudo() { :; }; checkupdates() { :; }; have_user() { return 1; }; ai_pending() { :; }
  as_user() { [ -n "$upd" ] || return 2; echo "$upd"; }
  as_root() { "$@"; }; probe_root() { echo NetworkManager.service; }
  failed_units() { [ ! -f "$TMPD/st.failed" ] || echo bad.service; }
  step_news() { :; }; ask_yn() { return 0; }; update_preflight() { return 0; }
  hm_before() { :; }; hm_clean() { :; }; rb_after_go() { :; }
  aurck_flag() { echo 1; }; step_aurck() { :; }
  db_sync_save() { echo "$TMPD/bak"; }; db_sync_restore() { call restore; }; db_sync_drop() { :; }
  pacman() { if [ "$1" = -Q ]; then cat "$TMPD/st.pkgs" 2>/dev/null; else echo 'chaotic-aur foo'; fi; }
  pm_run() {
    if [ "$stop" = pacman ] && [ "$*" = "pacman -Su" ]; then
      [ "$changed" = 0 ] || echo new > "$TMPD/st.pkgs"
      kill -INT "$BASHPID"
    fi
    if [ "$stop" = failsu ] && [ "$*" = "pacman -Su" ]; then
      [ "$changed" = 0 ] || echo new > "$TMPD/st.pkgs"
      return 1
    fi
  }
  reboot_pending() { return 1; }
  step_services() { call services; [ "$stop" != services ] || { : > "$TMPD/st.failed"; kill -INT "$BASHPID"; }; }
  step_autobuild() { :; }; step_rebuild() { :; }; step_orphans() { :; }; step_cache() { :; }
  step_pacnew() { :; }; step_reboot() { :; }; step_flatpak_unused() { :; }
  core_main > "$TMPD/st.out" 2>&1
)
calls() { j < "$TMPD/st.calls"; }
mkdir -p "$TMPD/stsvc"

st_run 0 all '' none
eq "manual run, nothing to update: services are asked" "services" "$(calls)"

st_run 1 root 'foo 1 -> 2' services
rm -f "$TMPD/st/running"   # root-main does this after exit 3
st_run 1 root '' none
eq "idle round after a stop: the failed unit is reported" "bad.service" "$(AAU_STATUS="$TMPD/st.status" st_get failed_units)"
eq "idle round: stale services are reported" "NetworkManager.service" "$(AAU_STATUS="$TMPD/st.status" st_get stale)"
eq "idle round: nothing is restarted or asked" "" "$(calls)"
eq "finished run: the failed units baseline is removed" "no" "$([ -e "$TMPD/st/failed.before" ] && echo yes || echo no)"

st_run 1 root 'foo 1 -> 2' pacman
eq "stopped before the upgrade: databases are put back" "restore" "$(calls)"
rm -f "$TMPD/st.pkgs"
st_run 1 root 'foo 1 -> 2' pacman 1
eq "stopped after packages changed: databases stay" "" "$(calls)"
rm -f "$TMPD/st.pkgs" "$TMPD/st/running" "$TMPD/st/failed.before"

echo '123 3 456' > "$TMPD/stsvc/last-run"
st_run 0 all '' none
eq "finished manual run clears needs you" "123 0 456" "$(cat "$TMPD/stsvc/last-run")"
echo '123 1 456' > "$TMPD/stsvc/last-run"
st_run 0 all '' none
eq "a failed service run stays failed" "123 1 456" "$(cat "$TMPD/stsvc/last-run")"

eq "exit 3 removes the run marker" 1 "$(grep -cF '[ "$rc" != 3 ] || rm -f -- "$STATE_DIR/running"' src/root-main.sh)"

# ---- pacman -Su that fails without changing anything: the databases of the separate -Sy are put back
rm -f "$TMPD/st.pkgs"; st_run 1 root 'foo 1 -> 2' failsu
eq "failed -Su, nothing changed: databases are put back" "restore" "$(calls)"
rm -f "$TMPD/st.pkgs"; st_run 1 root 'foo 1 -> 2' failsu 1
eq "failed -Su after packages changed: databases stay" "" "$(calls)"
rm -f "$TMPD/st.pkgs" "$TMPD/st/running" "$TMPD/st/failed.before"

out=$(
  as_user() { "$@"; }
  flatpak() { local a; read -r a; [ "$a" = n ] || echo ANSWER; [ "$2" != --user ] || printf '\n 1.\t \torg.a\t1\tr\n'; [ "$2" != --system ] || printf ' 1.\t \torg.b\t1\tr\n'; return 1; }
  flatpak_unused_list | awk '{print $2}' | paste -sd' ' -
)
eq "flatpak unused: both installations are listed, answering n" "org.a org.b" "$out"

# ---- Arch news skipped by the service stay unread
news_saved() ( # auto mode
  AAU_AUTO=$1; AAU_NEWS_MODE=$2; NEWS_LAST="$TMPD/news-seen"
  eval "$(sed -n '/^step_news() {/,/^}/p' src/engine.sh)"   # other test files replace it
  have_user() { return 0; }; cinfo() { :; }; pick() { :; }
  st() { [ "$1" != warn ] || echo "$2" >> "$TMPD/news-warn"; }
  as_user() { case "$1:${5:-}" in mktemp:*) echo "$TMPD/newsdir" ;; python3:list) echo '  1) [NEW] x' ;; python3:ts) echo 100 ;; esac; }
  as_root() { echo saved; }
  step_news </dev/null 2>/dev/null | grep -c 'saved$'
)
eq "news: a manual run marks them as seen" 1 "$(news_saved 0 ask)"
eq "news: a manual run with skip marks them as seen (they were shown)" 1 "$(news_saved 0 skip)"
eq "news: the service with skip leaves them unread" 0 "$(news_saved 1 skip)"
rm -f "$TMPD/news-warn"; news_saved 1 skip >/dev/null
eq "news: the service with skip does not warn" "" "$(cat "$TMPD/news-warn" 2>/dev/null)"
eq "news: the service with warn leaves them unread" 0 "$(news_saved 1 warn)"
eq "news: the service with warn reports the unread titles" "Unread Arch news (aau news): x" "$(cat "$TMPD/news-warn")"
