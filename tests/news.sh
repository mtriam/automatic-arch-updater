# tests/news.sh - sourced by tests/run.sh: aau news, the button of the notification, a stop answered by reading
eval "$(sed -n '/^news_cmd() {/,/^}/p' src/client.sh)"
(
  d=$TMPD/news; mkdir -p "$d"; NEWS_LAST=$d/last
  have_user() { :; }
  as_user() { case "$1" in mktemp) mkdir -p "$d/t"; echo "$d/t" ;; *) "$@" ;; esac; }
  as_root() { [ "${FAIL_ROOT:-0}" = 0 ] || return 1; cp "${@: -2:1}" "${@: -1}"; }
  python3() { case "$4" in list) [ "${NEWS_NONE:-0}" = 0 ] || return 10; echo '  1) [NEW] 2026-01-02  Step' ;; ts) echo 1000 ;; show) echo TEXT ;; esac; }
  news_cmd <<<1; echo "rc $? $(cat "$NEWS_LAST")"
  rm "$NEWS_LAST"; FAIL_ROOT=1; news_cmd <<<"" >/dev/null 2>&1; echo "unsaved $?"
  NEWS_NONE=1; news_cmd
) > "$TMPD/news-result" 2>&1
eq "aau news: shows, marks as seen, no expect markers" "Arch Linux news (1 newest, [NEW] = not seen yet):
  1) [NEW] 2026-01-02  Step
TEXT
Marked as seen. The service goes on at its next run (update now: aau).
rc 0 1000
unsaved 1
No unread Arch news." "$(sed '/^$/d' "$TMPD/news-result")"
(
  eval "$(sed -n '/^notify_wait_action() {/,/^}/p' src/notify.sh)"
  timeout() { echo news; }
  launch_gui() { echo "$*"; }
  notify_wait_action x
) > "$TMPD/news-button" 2>&1
eq "notification button: read news opens the news window of aau logs" 1 "$(grep -c '/usr/bin/aau-logs --news' "$TMPD/news-button")"
(
  d=$TMPD/newsstop; mkdir -p "$d"
  echo "x 3 $(( $(date +%s) - 60 )) y" > "$d/last-run"
  echo 'stop=a choice needs you: -> Select the news to read' > "$d/last.status"
  q() { PYTHONPATH=src command python3 -B -c 'import sys, aau_warnings as w; print(w.stop_expired(sys.argv[1], news_last=sys.argv[2]))' "$d" "$d/seen"; }
  q; : > "$d/seen"; q; touch -d '2000-01-01' "$d/seen"; q
  # without a path: the file next to the state folder (/var/lib/aau-news-last), never the one of this machine
  p() { PYTHONPATH=src command env -u AAU_NEWS_LAST python3 -B -c 'import sys, aau_warnings as w; print(w.stop_expired(sys.argv[1]))' "$d"; }
  p; : > "$d-news-last"; p
) > "$TMPD/news-stop" 2>&1
eq "a news stop ends once the news are read" 'False
True
False
False
True' "$(cat "$TMPD/news-stop")"

# aau news new / peek / seen, against a feed in a file
d=$TMPD/newsnew; mkdir -p "$d"
item() { printf '<item><title>%s</title><link>u</link><pubDate>%s</pubDate><description>&lt;p&gt;text of %s [Y/n]&lt;/p&gt;</description></item>' "$1" "$2" "$1"; }
printf '<rss><channel>%s%s</channel></rss>' "$(item Old 'Thu, 01 Jan 2026 00:00:00 +0000')" \
  "$(item Fresh 'Fri, 02 Jan 2026 00:00:00 +0000')" > "$d/feed.xml"
(
  export AAU_NEWS_URL="file://$d/feed.xml"; NEWS_LAST=$d/last; echo 1767225600 > "$NEWS_LAST"
  as_user() { "$@"; }
  as_root() { cp "${@: -2:1}" "${@: -1}"; }
  news_cmd peek; cat "$NEWS_LAST"
  news_cmd new; cat "$NEWS_LAST"
  news_cmd new
  news_cmd peek >/dev/null; echo "peek $?"
  news_cmd seen x 2>/dev/null; echo "seen $? $(cat "$NEWS_LAST")"
) > "$d/out" 2>&1
eq "aau news new / peek / seen" '1767312000
== Fresh (2026-01-02) ==
u
text of Fresh (Y/n)
1767225600
== Fresh (2026-01-02) ==
u
text of Fresh (Y/n)
Marked as seen. The service goes on at its next run (update now: aau).
1767312000
No unread Arch news.
peek 10
seen 1 1767312000' "$(sed '/^$/d' "$d/out")"
unset -f item

# a warning about unread news is not new once they are read
eq "a news warning is answered by reading" 'True False False' "$(PYTHONPATH=src python3 -B -c 'import aau_warnings as w
m = "Unread Arch news (aau news): x"
print(w.answered("2026-01-01", m, "2026-01-02"), w.answered("2026-01-03", m, "2026-01-02"), w.answered("2026-01-01", "other", "2026-01-02"))')"

# a repeated news warning of a run that changed nothing does not fill keep/
(
  eval "$(sed -n '/^record_history() {/,/^}/p' src/engine.sh)"
  d=$TMPD/newskeep; mkdir -p "$d"; STATE_DIR=$d; AAU_STATUS=$d/status; AAU_PART=root
  run() { # log-number rc [status lines...]
    LOG=$d/aau-$1.log; : > "$LOG"; local rc=$2; shift 2; printf '%s\n' "$@" > "$AAU_STATUS"
    record_history "$rc"; [ -e "$d/keep/${LOG##*/}" ] && echo kept || echo dropped
  }
  a='warn=Unread Arch news (aau news): A'
  run 1 0 "$a"; run 2 0 "$a"; run 3 0 'warn=Unread Arch news (aau news): B; A'
  run 4 0 "$a" repo_updated=2; run 5 0 "$a" 'warn=other'; run 6 1 "$a"
) > "$TMPD/news-keep" 2>&1
eq "history: only a repeated news warning of an idle run is not kept" 'kept dropped kept kept kept kept' "$(j < "$TMPD/news-keep")"
