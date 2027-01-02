# tests/notify.sh - notification policy, throttling and service state tracking
source src/notify.sh

R="none of the mirrors listed by the API is healthy (no active mirror would be left)"
eq "hm advice: cachyos" "Mirrors cachyos-v4: none is synced now, list unchanged. This usually passes; checked again next run." \
  "$(NT_LANGS="" warn_text "hm: mirror lists left unchanged (exit 2): cachyos-v4: $R")"
eq "hm advice: arch" "Mirrors arch: none is up to date (https), list unchanged. If this repeats, refresh /etc/pacman.d/mirrorlist." \
  "$(NT_LANGS="" warn_text "hm: no healthy mirror found (exit 1): arch: $R")"
eq "hm advice: no detail" "Mirror check: mirror lists left unchanged (exit 2)" \
  "$(NT_LANGS="" warn_text "hm: mirror lists left unchanged (exit 2)")"

unset AAU_NOTIFY AAU_NOTIFY_ENABLE AAU_NOTIFY_LEVEL AAU_NOTIFY_UPDATED AAU_NOTIFY_WAITING
unset AAU_NOTIFY_REBOOT AAU_NOTIFY_RESTART AAU_NOTIFY_AUR AAU_NOTIFY_WARN AAU_NOTIFY_NEEDS
unset AAU_NOTIFY_FAILED AAU_NOTIFY_REFUSED AAU_NOTIFY_BUTTONS AAU_NOTIFY_ACTIONS AAU_NOTIFY_ICONS AAU_NOTIFY_SUCCESS
unset AAU_NOTIFY_WARNMAX AAU_NOTIFY_WARN_MAX AAU_NOTIFY_STALE_HOURS AAU_STALE_HOURS AAU_NOTIFY_REPEAT
load_catalog
notify_apply_config
eq "notify defaults enabled" yes "$NT_ENABLED"
eq "notify defaults level" on "$NT_LEVEL"
eq "routine success reports off by default" no "$NT_SUCCESS"
notify_class_visible updated && ok || bad "notify on includes routine updates" visible hidden
V[$(idx_of nt.level)]=alert
notify_apply_config
notify_class_visible updated && bad "alert hides routine updates" hidden visible || ok
notify_class_visible needs && ok || bad "alert keeps needs-you alerts" visible hidden
V[$(idx_of nt.level)]=all
notify_apply_config
eq "all level allows update-free reports" all "$NT_LEVEL"
AAU_NOTIFY=0
notify_apply_config
eq "legacy AAU_NOTIFY=0 disables notifications" no "$NT_ENABLED"
unset AAU_NOTIFY
AAU_NOTIFY_SUCCESS=yes
notify_apply_config
eq "routine success environment override" yes "$NT_SUCCESS"
unset AAU_NOTIFY_SUCCESS
AAU_NOTIFY_REPEAT=00060
notify_apply_config
eq "numeric legacy repeat override is parsed as decimal" 60 "$NT_REPEAT_SECONDS"
unset AAU_NOTIFY_REPEAT

# without notify-send nothing is delivered: notify_send must say so (the log then shows "undelivered", not "sent")
( PATH=/nonexistent; notify_send -- x y >/dev/null 2>&1 ); eq "notify_send: no notify-send = not delivered" 1 "$?"

NT_ENABLED=yes; NT_LEVEL=alert; NT_UPDATED=yes; NT_WAITING=no; NT_REBOOT=no
NT_RESTART=no; NT_OUTDATED=no; NT_AUR=no; NT_WARN=no; NT_NEEDS=yes; NT_FAILED=yes; NT_REFUSED=no
NT_SUCCESS=no; NT_WARNMAX=4; NT_REPEAT_SECONDS=86400; NT_ICONS=no; NT_BUTTONS=no
STATE_DIR="$TMPD/notify-state"; mkdir -p "$STATE_DIR"
AAU_STATUS="$TMPD/notify-status"
printf 'repo_updated=2\nrepo_names=foo bar\n' > "$AAU_STATUS"
notify_send() { printf '%s\n' "$*" >> "$TMPD/notify-sent"; }
notify_has_actions() { return 1; }
notify_icon_args() { NOTIFY_ICON_ARGS=(); }
auto_notify 0
eq "alert level suppresses update-only report" "" "$(cat "$TMPD/notify-sent" 2>/dev/null)"

NT_LEVEL=on
: > "$TMPD/notify-sent"
auto_notify 0
eq "clean successful update report can be suppressed" "" "$(cat "$TMPD/notify-sent" 2>/dev/null)"

printf 'repo_updated=2\nrepo_names=foo bar\nrestarted=sshd.service\n' > "$AAU_STATUS"
NT_RESTART=yes
auto_notify 0
grep -qF 'Restarted service(s): sshd.service' "$TMPD/notify-sent" &&
  ok || bad "restart notice remains when routine reports are disabled" "restart line" "$(cat "$TMPD/notify-sent" 2>/dev/null | tr '\n' ' ')"
NT_RESTART=no

# restarted and outdated services have a switch each
printf 'repo_updated=1\nrestarted=sshd.service\nstale=dbus.service\n' > "$AAU_STATUS"
: > "$TMPD/notify-sent"; NT_OUTDATED=yes; auto_notify 0
eq "outdated services stay when restarted ones are off" "1 0" \
  "$(grep -c 'still running old code: dbus.service' "$TMPD/notify-sent") $(grep -c 'Restarted service' "$TMPD/notify-sent")"
NT_OUTDATED=no

# a standing reminder is not repeated by every update when routine reports are off
reminder_round() { : > "$TMPD/notify-sent"; printf "$1" > "$AAU_STATUS"; auto_notify 0 >/dev/null; grep -c pacnew "$TMPD/notify-sent"; }
NT_WAITING=yes; rm -f "$STATE_DIR/notify.reminders" "$STATE_DIR/notify.last"
eq "reminder: new one is sent" 1 "$(reminder_round 'repo_updated=1\npacnew=1\n')"
eq "reminder: not repeated by the next update" 0 "$(reminder_round 'repo_updated=1\npacnew=1\n')"
eq "reminder: not repeated by a round without updates" 0 "$(reminder_round 'pacnew=1\n')"
eq "reminder: a changed one is sent" 1 "$(reminder_round 'repo_updated=1\npacnew=2\n')"
reminder_round 'repo_updated=1\n' >/dev/null
eq "reminder: sent again after it was resolved" 1 "$(reminder_round 'repo_updated=1\npacnew=2\n')"
NT_RESTART=yes
eq "reminder: not repeated along with other news" 0 "$(reminder_round 'repo_updated=1\npacnew=2\nrestarted=sshd.service\n')"
NT_RESTART=no
read -r wk _ < "$STATE_DIR/notify.reminders"; printf '%s 1\n' "$wk" > "$STATE_DIR/notify.reminders"
eq "reminder: sent again after nt.remind" 1 "$(reminder_round 'repo_updated=1\npacnew=2\n')"
reminder_round 'repo_updated=1\npacnew=2\n' >/dev/null
eq "reminder: an update with only an old one stays silent" "" "$(cat "$TMPD/notify-sent")"
NT_WAITING=no; unset -f reminder_round

# a failed AUR build is reported once for each package and version
build_round() { : > "$TMPD/notify-sent"; printf "$1" > "$AAU_STATUS"; auto_notify 0 >/dev/null; grep -c 'foo:' "$TMPD/notify-sent"; }
NT_ENABLED=yes; NT_LEVEL=on; NT_AUR=yes; rm -f "$STATE_DIR"/notify.*
eq "failed build: reported" 1 "$(build_round 'aur_note=AUR auto-build: foo: build failed (log ab-foo.log)\nab_failver=foo 1.0-1\n')"
eq "failed build: not again while paused" 0 "$(build_round 'aur_note=AUR auto-build: foo: the last build failed less than 6 h ago: build failed (log ab-foo.log)\n')"
eq "failed build: not again after a retry" 0 "$(build_round 'aur_note=AUR auto-build: foo: build failed (log ab-foo.log)\nab_failver=foo 1.0-1\n')"
rm -f "$STATE_DIR/notify.last"
eq "failed build: a new version is reported" 1 "$(build_round 'aur_note=AUR auto-build: foo: build failed (log ab-foo.log)\nab_failver=foo 1.1-1\n')"
NT_AUR=no; unset -f build_round

# a cooldown is no news
: > "$TMPD/notify-sent"; rm -f "$STATE_DIR"/notify.*
printf 'aur_note=AUR auto-build: foo: cooling down; bar: no upstream commit is 3 day(s) old yet (cooling down)\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
eq "cooldown: no notification" "" "$(cat "$TMPD/notify-sent")"

# a round that waits for you for days: one notification, which says since when
: > "$TMPD/notify-sent"; rm -f "$STATE_DIR"/notify.* "$STATE_DIR"/stale.*
NT_NEEDS=yes; NT_STALE_SECONDS=259200
echo $(( $(date +%s) - 345600 )) > "$STATE_DIR/last-ok"
printf 'stop=a pacman question needs you: x\n' > "$AAU_STATUS"
auto_notify 3 >/dev/null; stale_watch 3 >/dev/null
eq "waiting for days: one notification, with the date" "1 1" \
  "$(grep -c -e 'needs you' -e 'no successful update' "$TMPD/notify-sent") $(grep -c 'Last successful round' "$TMPD/notify-sent")"
rm -f "$STATE_DIR/last-ok"

# a refusal that your review settled while the round was still running is not news
(
  SVC_STATE=$TMPD/svc-settled; mkdir -p "$SVC_STATE"; NT_REFUSED=yes
  printf 'ab_refused=foo: recipe changed\nab_refused=bar: new maintainer\n' > "$AAU_STATUS"
  printf 'foo\tfoo\t1\t1-1\tnote\trecipe accepted: waits for the service\nbar\tbar\t1\t1-1\trefused\tnew maintainer\n' \
    > "$SVC_STATE/ab-status.tsv"
  : > "$TMPD/notify-sent"; rm -f "$STATE_DIR"/notify.*
  refusal_notify >/dev/null
  echo "$(grep -c 'foo:' "$TMPD/notify-sent") $(grep -c 'bar:' "$TMPD/notify-sent")"
) > "$TMPD/settled-result" 2>&1
eq "refusal: accepted during the round is not notified" "0 1" "$(cat "$TMPD/settled-result")"

# the latest notices are remembered, not only the last one
rm -f "$STATE_DIR"/notify.*; NT_REPEAT_SECONDS=86400
notify_record_repeat "$STATE_DIR/notify.last" aaa 1000
notify_record_repeat "$STATE_DIR/notify.last" bbb 1001
rc_is "repeat memory: A, B, A stays quiet" 1 notify_repeat_due "$STATE_DIR/notify.last" aaa 1002
rc_is "repeat memory: due after nt.repeat" 0 notify_repeat_due "$STATE_DIR/notify.last" aaa 90000

# a failed download: quiet the first time, reported the second time in a row
net_round() { : > "$TMPD/notify-sent"; printf "$1" > "$AAU_STATUS"; auto_notify "$2" >/dev/null; grep -c 'aau: failed' "$TMPD/notify-sent"; }
NT_FAILED=yes; rm -f "$STATE_DIR"/notify.*
eq "download failure: first round quiet" 0 "$(net_round 'net_fail=1\n' 1)"
eq "download failure: second round reported" 1 "$(net_round 'net_fail=1\n' 1)"
net_round '' 0 >/dev/null; rm -f "$STATE_DIR/notify.last"
eq "download failure: a good round starts over" 0 "$(net_round 'net_fail=1\n' 1)"
eq "other failure: reported at once" 1 "$(net_round '' 1)"
unset -f net_round

# with buttons the desktop names the button, the hook and a plain notification keep the command
save_fn notify_has_actions; save_fn notify_wait_background
notify_has_actions() { return 0; }; notify_wait_background() { printf '%s\n' "$*" >> "$TMPD/notify-sent"; }
: > "$TMPD/notify-sent"; rm -f "$STATE_DIR"/notify.* "$STATE_DIR/notifications.log"; NT_WAITING=yes
printf 'pacnew=2\norphans=3\n' > "$AAU_STATUS"; auto_notify 0 >/dev/null
eq "buttons: the desktop points to the button" "2 0" \
  "$(grep -c "'Show status', then Enter" "$TMPD/notify-sent") $(grep -c "run 'aau'" "$TMPD/notify-sent")"
eq "buttons: the log keeps the commands" 1 "$(grep -c "run 'aau'" "$STATE_DIR/notifications.log")"
notify_has_actions() { return 1; }; : > "$TMPD/notify-sent"; rm -f "$STATE_DIR"/notify.*
auto_notify 0 >/dev/null
eq "no buttons: the command stays" 2 "$(grep -c "run 'aau'" "$TMPD/notify-sent")"
NT_WAITING=no; restore_fn notify_has_actions; restore_fn notify_wait_background

: > "$TMPD/notify-sent"
NT_SUCCESS=yes
printf 'repo_updated=2\nrepo_names=foo bar\n' > "$AAU_STATUS"
auto_notify 0
grep -qF 'aau: system updated' "$TMPD/notify-sent" &&
  grep -qF 'Updated 2 repo package(s): foo bar' "$TMPD/notify-sent" &&
  ok || bad "on level reports package updates" "title and update count" "$(cat "$TMPD/notify-sent" 2>/dev/null | tr '\n' ' ')"

: > "$TMPD/notify-sent"
printf 'repo_updated=2\nrepo_names=foo bar\nwarn=mirror health warning\n' > "$AAU_STATUS"
NT_SUCCESS=no
NT_WARN=yes
auto_notify 0
grep -qF 'aau: updated, with warnings' "$TMPD/notify-sent" &&
  grep -qF 'mirror health warning' "$TMPD/notify-sent" &&
  ok || bad "non-fatal warning changes report title" "warning title and body" "$(cat "$TMPD/notify-sent" 2>/dev/null | tr '\n' ' ')"
NT_SUCCESS=yes

: > "$TMPD/notify-sent"
service_failure_notify
service_failure_notify
eq "service failure alert is deduplicated" 1 "$(wc -l < "$TMPD/notify-sent")"

NT_STALE_SECONDS=3600
stale_watch 4
[ ! -e "$STATE_DIR/last-ok" ] && [ -s "$STATE_DIR/stale.since" ] &&
  ok || bad "first postponement starts tracking time without success" "only stale.since" "unexpected state"

NT_STALE_SECONDS=0
stale_watch 0
[[ $(cat "$STATE_DIR/last-ok") =~ ^[0-9]+$ ]] && ok || bad "stale disabled still records last success" timestamp missing

# Malformed notification timestamps are ignored instead of entering shell arithmetic.
printf 'not-a-timestamp\n' > "$STATE_DIR/stale.notified"
NT_STALE_SECONDS=3600
printf '%s\n' "$(( $(date +%s) - 7200 ))" > "$STATE_DIR/last-ok"
stale_watch 4
eq "malformed stale alert timestamp is safely replaced" 2 "$(wc -l < "$TMPD/notify-sent")"

# AUR updates waiting: names are shown while the list is short
NT_LEVEL=on; NT_WAITING=yes; NT_SUCCESS=yes; NT_REPEAT_SECONDS=86400
: > "$TMPD/notify-sent"
printf 'aur_pending=2\naur_pending_names=foo-bin bar\n' > "$AAU_STATUS"
auto_notify 0
grep -qF "2 AUR update(s) waiting (foo-bin bar): run 'aau'" "$TMPD/notify-sent" &&
  ok || bad "AUR waiting notice lists the names" "names in brackets" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
: > "$TMPD/notify-sent"
longname=$(printf 'x%.0s' $(seq 1 200))
printf 'aur_pending=2\naur_pending_names=%s\n' "$longname" > "$AAU_STATUS"
auto_notify 0
grep -qF "2 AUR update(s) waiting: run 'aau'" "$TMPD/notify-sent" &&
  ok || bad "AUR waiting notice drops a very long list" "count only" "$(tr '\n' ' ' < "$TMPD/notify-sent")"

# ---- a routine report is decided on what is shown, not on raw status keys
NT_LEVEL=on; NT_SUCCESS=no; NT_WAITING=no; NT_RESTART=no; NT_UPDATED=yes; NT_REPEAT_SECONDS=86400
: > "$TMPD/notify-sent"
printf 'repo_updated=11\nrepo_names=a b\norphans=1\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
eq "hidden waiting items do not make a clean update special" "" "$(cat "$TMPD/notify-sent")"
: > "$TMPD/notify-sent"
printf 'repo_updated=2\nrepo_names=a b\nrestarted=x.service\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
eq "hidden restart notice does not make a clean update special" "" "$(cat "$TMPD/notify-sent")"
NT_WAITING=yes
: > "$TMPD/notify-sent"
printf 'repo_updated=11\nrepo_names=a b\norphans=1\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
grep -qF "1 orphan package(s) left" "$TMPD/notify-sent" &&
  ok || bad "visible waiting items still send the report" "orphan line" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
: > "$TMPD/notify-sent"
NT_REBOOT=yes
printf 'repo_updated=2\nrepo_names=a b\nreboot_hint=systemd\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
grep -qF "Reboot recommended" "$TMPD/notify-sent" &&
  ok || bad "a reboot recommendation is not routine" "reboot line" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
NT_SUCCESS=yes

# the reboot recommendation does not depend on the package list
NT_LEVEL=on; NT_SUCCESS=no; NT_UPDATED=no; NT_REBOOT=yes; NT_REPEAT_SECONDS=86400
: > "$TMPD/notify-sent"
printf 'repo_updated=2\nrepo_names=systemd foo\nreboot_hint=systemd\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
grep -qF 'Reboot recommended: updated systemd' "$TMPD/notify-sent" &&
  ok || bad "reboot recommendation survives nt.updated=no" "reboot line" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
grep -qF 'Updated 2 repo package(s)' "$TMPD/notify-sent" &&
  bad "nt.updated=no hides the package list" "absent" "present" || ok
NT_UPDATED=yes; NT_SUCCESS=yes

# notifications.log: one line per notification; newlines of the body encoded, control characters removed
rm -f "$STATE_DIR/notifications.log"
notify_log critical $'aau: x\ty' $'line1\nline2\x01\t[Y/n]' sent
eq "notify_log: one line" 1 "$(wc -l < "$STATE_DIR/notifications.log")"
eq "notify_log: urgency, state, title" "critical|sent|aau: x y" "$(awk -F'\t' '{print $2 "|" $3 "|" $4}' "$STATE_DIR/notifications.log")"
eq "notify_log: body newline encoded, control chars gone" "line1|line2 [Y/n]" "$(awk -F'\t' '{print $5}' "$STATE_DIR/notifications.log" | tr '\036' '|')"
# the same report twice: logged as sent, then as throttled
NT_LEVEL=on; NT_SUCCESS=yes; NT_WAITING=yes; NT_REPEAT_SECONDS=86400
rm -f "$STATE_DIR/notifications.log" "$STATE_DIR/notify.last"
printf 'orphans=3\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
auto_notify 0 >/dev/null
eq "auto_notify: logged as sent, then throttled" "sent throttled" "$(cut -f3 "$STATE_DIR/notifications.log" | j)"

# Filtered notification content is retained for the logs view without being sent.
rm -f "$STATE_DIR/notifications.log"
NT_ENABLED=yes; NT_LEVEL=alert; NT_UPDATED=yes; NT_SUCCESS=yes
: > "$TMPD/notify-sent"
printf 'repo_updated=2\nrepo_names=foo bar\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
eq "auto_notify: alert-hidden update is logged as filtered" filtered "$(cut -f3 "$STATE_DIR/notifications.log" | j)"
eq "auto_notify: alert-hidden update is not sent" "" "$(cat "$TMPD/notify-sent")"

rm -f "$STATE_DIR/notifications.log"
NT_ENABLED=no; NT_LEVEL=all
auto_notify 0 >/dev/null
eq "auto_notify: disabled notifications are logged as filtered" filtered "$(cut -f3 "$STATE_DIR/notifications.log" | j)"
eq "auto_notify: disabled notifications are not sent" "" "$(cat "$TMPD/notify-sent")"

# The service reports as "waiting" only what needs a manual run (aur_pending); what the auto-build installed is "updated".
NT_ENABLED=yes; NT_LEVEL=on; NT_UPDATED=yes; NT_WAITING=yes; NT_SUCCESS=yes
rm -f "$STATE_DIR/notify.last"
: > "$TMPD/notify-sent"
printf 'aur_updated=1\naur_names=noctalia-git\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
grep -qF 'Updated 1 AUR package(s): noctalia-git' "$TMPD/notify-sent" &&
  ok || bad "auto_notify: built AUR package is reported updated" "update line" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
grep -qF 'AUR update(s) waiting' "$TMPD/notify-sent" &&
  bad "auto_notify: built AUR package is not reported waiting" "no waiting line" "$(tr '\n' ' ' < "$TMPD/notify-sent")" || ok

rm -f "$STATE_DIR/notify.last"
: > "$TMPD/notify-sent"
printf 'aur_updated=1\naur_names=noctalia-git\naur_pending=1\naur_pending_names=another-git\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
grep -qF '1 AUR update(s) waiting (another-git)' "$TMPD/notify-sent" &&
  ok || bad "auto_notify: a package for a manual run stays waiting" "another-git" "$(tr '\n' ' ' < "$TMPD/notify-sent")"

# warnings only (exit 2) are not a failure: switching failure alerts off must not hide the warnings report
NT_ENABLED=yes; NT_LEVEL=on; NT_WARN=yes; NT_FAILED=no; NT_REPEAT_SECONDS=86400
rm -f "$STATE_DIR/notify.last"; : > "$TMPD/notify-sent"
printf 'warn=something odd\n' > "$AAU_STATUS"
auto_notify 2 >/dev/null
grep -qF 'aau: warnings' "$TMPD/notify-sent" &&
  ok || bad "auto_notify: exit 2 is reported although failure alerts are off" "warnings report" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
NT_FAILED=yes

# ---- translated notifications (po/notify, gettext domain aau-notify)
eq "T: English when no language is set" "Updated 3 repo package(s): a b" "$(NT_LANGS="" T "Updated %s repo package(s): %s" 3 "a b")"
eq "notify_detect_langs: AAU_LANG with an encoding" "de_DE:de" "$(AAU_LANG=de_DE.UTF-8; notify_detect_langs; printf '%s' "$NT_LANGS")"
eq "notify_detect_langs: AAU_LANG=C is English" "" "$(AAU_LANG=C; notify_detect_langs; printf '%s' "$NT_LANGS")"
eq "notify_detect_langs: the user session, LANGUAGE first" "fr:en" "$(
  unset AAU_LANG; AAU_LOCALE_CONF=/nonexistent
  systemctl() { printf 'LANG=fr_FR.UTF-8\nLANGUAGE=fr:en\n'; }
  notify_detect_langs; printf '%s' "$NT_LANGS")"
printf 'LANG="pl_PL.UTF-8"\n' > "$TMPD/locale.conf"
eq "notify_detect_langs: English first in LANGUAGE stays English" "en_US:en" "$(
  unset AAU_LANG
  systemctl() { printf 'LANG=pl_PL.UTF-8\nLANGUAGE=en_US:pl\n'; }
  notify_detect_langs; printf '%s' "$NT_LANGS")"
eq "notify_detect_langs: /etc/locale.conf when the session has nothing" "pl_PL:pl" "$(
  unset AAU_LANG; AAU_LOCALE_CONF="$TMPD/locale.conf"
  systemctl() { :; }
  notify_detect_langs; printf '%s' "$NT_LANGS")"
if command -v msgfmt >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  mkdir -p "$TMPD/ntloc/de/LC_MESSAGES"
  msgfmt -o "$TMPD/ntloc/de/LC_MESSAGES/aau-notify.mo" po/notify/de.po
  old_locale_dir=$LOCALE_DIR; LOCALE_DIR="$TMPD/ntloc"
  eq "T: German" "Neustart nötig: Ein neuerer Kernel ist installiert" "$(NT_LANGS=de T "Reboot needed: a newer kernel is installed")"
  eq "T: German, with a placeholder" "Neu gestartete Dienste: sshd.service" "$(NT_LANGS=de T "Restarted service(s): %s" sshd.service)"
  eq "T: a language without a catalog stays English" "Restarted service(s): x" "$(NT_LANGS=xx:yy T "Restarted service(s): %s" x)"
  NT_ENABLED=yes; NT_LEVEL=on; NT_SUCCESS=yes; NT_UPDATED=yes; NT_RESTART=yes; NT_LANGS=de
  rm -f "$STATE_DIR/notify.last"; : > "$TMPD/notify-sent"
  printf 'repo_updated=2\nrepo_names=foo bar\nrestarted=sshd.service\n' > "$AAU_STATUS"
  auto_notify 0 >/dev/null
  grep -qF 'aau: System aktualisiert' "$TMPD/notify-sent" &&
    grep -qF 'Aktualisierte Repository-Pakete (2): foo bar' "$TMPD/notify-sent" &&
    grep -qF 'Neu gestartete Dienste: sshd.service' "$TMPD/notify-sent" &&
    ok || bad "auto_notify: the whole report is translated" "German title and lines" "$(tr '\n' ' ' < "$TMPD/notify-sent")"
  NT_LANGS=""; LOCALE_DIR=$old_locale_dir
else
  echo "skipping the notification translation tests (no msgfmt or python3)"
fi

# ---- aur_note_text: the prefix and the fixed reasons are translated, anything else stays as it is
eq "aur_note_text: English without a language" \
   "AUR auto-build: foo: cooling down; bar: build failed (log ab-bar.log)"$'\n-> aau-logs: AUR, Enter' \
   "$(NT_LANGS="" aur_note_text "AUR auto-build: foo: cooling down; bar: build failed (log ab-bar.log)")"
eq "aur_note_text: another prefix is left alone" "AUR auto-build skipped: something else" \
   "$(NT_LANGS=pl aur_note_text "AUR auto-build skipped: something else")"
if command -v msgfmt >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  mkdir -p "$TMPD/ntloc2/pl/LC_MESSAGES"
  msgfmt -o "$TMPD/ntloc2/pl/LC_MESSAGES/aau-notify.mo" po/notify/pl.po
  old_locale_dir=$LOCALE_DIR; LOCALE_DIR="$TMPD/ntloc2"
  eq "aur_note_text: Polish, unknown reasons stay English" \
     "Automatyczna budowa AUR: noctalia-git: żaden commit upstream nie ma jeszcze 3 dni (trwa okres oczekiwania); x: other"$'\n-> aau-logs: AUR, Enter' \
     "$(NT_LANGS=pl aur_note_text "AUR auto-build: noctalia-git: no upstream commit is 3 day(s) old yet (cooling down); x: other")"
  LOCALE_DIR=$old_locale_dir
else
  echo "skipping the aur_note_text translation test (no msgfmt or python3)"
fi


eq "warn_text: English without a language" "AUR check found problems: umbriel-git" \
   "$(NT_LANGS="" warn_text "AUR check found problems: umbriel-git")"
eq "warn_text: an unknown warning stays" "warning: something else" "$(NT_LANGS="" warn_text "warning: something else")"
if command -v msgfmt >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  old_locale_dir=$LOCALE_DIR; LOCALE_DIR="$TMPD/ntloc2"
  eq "warn_text: Polish, check result" "Kontrola AUR wykryła problemy: umbriel-git" \
     "$(NT_LANGS=pl warn_text "AUR check found problems: umbriel-git")"
  eq "warn_text: Polish, ignored upgrade" "umbriel-git: pominięto aktualizację (1-1 => 2-1)" \
     "$(NT_LANGS=pl warn_text "warning: umbriel-git: ignoring package upgrade (1-1 => 2-1)")"
  eq "aur_note_text: Polish, missing tool" "Pominięto automatyczną budowę AUR: brakuje 'git'" \
     "$(NT_LANGS=pl aur_note_text "AUR auto-build skipped: 'git' is missing")"
  LOCALE_DIR=$old_locale_dir
fi

# ---- the note of a postponed auto-build and the strict-mode refusal reasons are translated
eq "aur_note_text: the engine still writes the cooldown note that is translated" 1 \
   "$(grep -cF 'no upstream commit is $days day(s) old yet (cooling down)' src/engine.sh)"
eq "postpone reason: the engine still writes the translated sentences" "1 1" \
   "$(grep -cF 'POWER_WHY="on battery (AC power required)"' src/engine.sh) $(grep -cF 'st postpone_reason "the system is going to sleep or shutting down"' src/engine.sh)"
eq "aur_note_text: postponed, English" "AUR auto-build postponed: low battery (28%, limit 30%)" \
   "$(NT_LANGS="" aur_note_text "AUR auto-build postponed: low battery (28%, limit 30%)")"
eq "aur_note_text: postponed, a reason that is not known stays" "AUR auto-build postponed: something else" \
   "$(NT_LANGS="" aur_note_text "AUR auto-build postponed: something else")"
ref_en="umbriel-git: recipe variable changed: depends (after reviewing, update with aau or use aau --accept-aur umbriel-git; aau-logs: AUR tab, a)"
eq "refusal_text: English stays as it is" "$ref_en" "$(NT_LANGS="" refusal_text "$ref_en")"
eq "refusal_text: another reason stays as it is" "foo: new source host https://x.example" \
   "$(NT_LANGS="" refusal_text "foo: new source host https://x.example")"
eq "refusal_text: a line without a package name stays" "xyz" "$(refusal_text xyz)"
if command -v msgfmt >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  mkdir -p "$TMPD/ntloc4/pl/LC_MESSAGES"
  msgfmt -o "$TMPD/ntloc4/pl/LC_MESSAGES/aau-notify.mo" po/notify/pl.po
  old_locale_dir=$LOCALE_DIR; LOCALE_DIR="$TMPD/ntloc4"
  eq "aur_note_text: Polish, postponed (battery)" \
     "Automatyczna budowa AUR odroczona: niski poziom baterii (28%, limit 30%)" \
     "$(NT_LANGS=pl aur_note_text "AUR auto-build postponed: low battery (28%, limit 30%)")"
  eq "aur_note_text: Polish, postponed (package manager)" \
     "Automatyczna budowa AUR odroczona: działa inny menedżer pakietów" \
     "$(NT_LANGS=pl aur_note_text "AUR auto-build postponed: another package manager is running")"
  eq "aur_note_text: Polish, postponed (AC power)" \
     "Automatyczna budowa AUR odroczona: zasilanie z baterii (wymagane zasilanie sieciowe)" \
     "$(NT_LANGS=pl aur_note_text "AUR auto-build postponed: on battery (AC power required)")"
  eq "aur_note_text: Polish, postponed (going to sleep)" \
     "Automatyczna budowa AUR odroczona: system przechodzi w stan uśpienia lub się wyłącza" \
     "$(NT_LANGS=pl aur_note_text "AUR auto-build postponed: the system is going to sleep or shutting down")"
  eq "refusal_text: Polish, recipe variable" \
     "umbriel-git: zmieniono zmienną receptury: depends (po przejrzeniu zaktualizuj przez aau lub użyj aau --accept-aur umbriel-git; aau-logs: AUR → a)" \
     "$(NT_LANGS=pl refusal_text "$ref_en")"
  LOCALE_DIR=$old_locale_dir
else
  echo "skipping the postponed/refusal translation tests (no msgfmt or python3)"
fi

# ---- services on old code: a reminder to restart the computer, no restart button (aau --restart-services stays)
NT_ENABLED=yes; NT_LEVEL=on; NT_RESTART=yes; NT_OUTDATED=yes; NT_WAITING=yes; NT_LANGS=""; NT_REPEAT_SECONDS=86400
save_fn notify_wait_action
notify_has_actions() { return 0; }
notify_wait_action() { printf '%s\n' "$*" >> "$TMPD/notify-actions"; }
rm -f "$STATE_DIR/notify.last"; : > "$TMPD/notify-actions"
printf 'stale=a.service b.service\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null; wait
grep -qF 'restart=' "$TMPD/notify-actions" && bad "stale services get no restart button" absent present || ok
grep -qF 'Restart the computer when convenient.' "$TMPD/notify-actions" &&
  ok || bad "stale services: the reboot hint" "hint" "$(cat "$TMPD/notify-actions")"
rm -f "$STATE_DIR/notify.last"; : > "$TMPD/notify-actions"
printf 'stale=a.service\nreboot=1\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null; wait
grep -qF 'Restart the computer when convenient.' "$TMPD/notify-actions" &&
  bad "no second reboot line when a reboot is already asked for" absent present || ok
restore_fn notify_wait_action
notify_has_actions() { return 1; }

restart_case() { # answer -> the units handed to systemctl restart
  (
    AAU_SERVICES_PROT="dbus*"; AAU_SERVICES_KEEP=""; AAU_SERVICES_ALLOW=""
    : > "$TMPD/restarted"
    as_root() {
      if [ "$1" = systemctl ]; then shift 3; printf '%s\n' "$*" > "$TMPD/restarted"
      elif [ ! -s "$TMPD/restarted" ]; then printf 'a.service\ndbus.service\nb.service\n'; fi
    }
    systemctl() { return 0; }
    sleep() { :; }
    restart_services_now <<<"$1" >/dev/null
    cat "$TMPD/restarted"
  )
}
eq "restart: Enter = all but the protected" "a.service b.service" "$(restart_case '')"
eq "restart: 0 = all" "a.service dbus.service b.service" "$(restart_case 0)"
eq "restart: a protected unit when picked" "dbus.service" "$(restart_case 2)"
eq "restart: n = nothing" "" "$(restart_case n)"

# ---- the notify hook
save_fn notify_send
NT_LANGS=""; hlog="$TMPD/hook-log"
# the file checks are real; only the owner is faked (the tests do not run as root)
stat() { if [ "$2" = %u ]; then echo "${HOOK_OWNER:-0}"; else command stat "$@"; fi; }
rm -f "$NOTIFY_HOOK"; chmod 700 "$TMPD"
rc_is "hook: no file" 1 hook_check
printf '#!/bin/sh\n{ printf "%%s|%%s|" "$1" "$2"; cat; } >> "%s"\n' "$hlog" > "$NOTIFY_HOOK"
chmod 644 "$NOTIFY_HOOK"; rc_is "hook: not executable" 1 hook_check
chmod 775 "$NOTIFY_HOOK"; rc_is "hook: writable by the group" 1 hook_check
chmod 755 "$NOTIFY_HOOK"; rc_is "hook: accepted" 0 hook_check
HOOK_OWNER=1000; rc_is "hook: not owned by root" 1 hook_check; HOOK_OWNER=0
mv "$NOTIFY_HOOK" "$TMPD/hook-real"; ln -s "$TMPD/hook-real" "$NOTIFY_HOOK"
rc_is "hook: a symbolic link is refused" 1 hook_check
rm "$NOTIFY_HOOK"; mv "$TMPD/hook-real" "$NOTIFY_HOOK"

desk() { printf 'desktop\n' >> "$TMPD/desk-log"; return "${DESK_RC:-0}"; }
hook_case() { # mode desktop-exit-status -> "rc desktop-calls hook-calls"
  local rc
  : > "$TMPD/desk-log"; : > "$hlog"
  NT_HOOK=$1 DESK_RC=$2 notify_deliver critical title body desk >/dev/null; rc=$?
  echo "$rc $(wc -l < "$TMPD/desk-log") $(wc -l < "$hlog")"
}
eq "hook fallback: desktop works" "0 1 0" "$(hook_case fallback 0)"
eq "hook fallback: desktop fails" "0 1 1" "$(hook_case fallback 1)"
eq "hook both" "0 1 1" "$(hook_case both 0)"
eq "hook both: desktop fails, the hook counts" "0 1 1" "$(hook_case both 1)"
eq "hook only" "0 0 1" "$(hook_case only 0)"
eq "hook off" "1 1 0" "$(hook_case off 1)"
# the desktop with buttons runs in the background: its late failure still reaches the hook of "fallback"
bg_case() { # mode notify-send-exit-status -> hook calls
  : > "$hlog"
  (
    timeout() { if [ "$2" = notify-send ]; then return "$BG_RC"; else command timeout "$@"; fi; }
    NT_HOOK=$1 BG_RC=$2 notify_deliver critical title body notify_wait_background x >/dev/null
    wait
  )
  wc -l < "$hlog"
}
eq "hook fallback: background desktop fails" 1 "$(bg_case fallback 1)"
eq "hook fallback: background desktop works" 0 "$(bg_case fallback 0)"
eq "hook fallback: no button pressed in time is delivered" 0 "$(bg_case fallback 124)"
eq "hook both: a background failure does not send twice" 1 "$(bg_case both 1)"
eq "hook off: a background failure sends nothing" 0 "$(bg_case off 1)"
unset -f bg_case
: > "$hlog"; NT_HOOK=only notify_deliver normal $'a\nb' $'l1\nl2\x1b[0m $(id)' desk >/dev/null
eq "hook: arguments and text, as data" 'normal|a b|l1 l2[0m $(id)' "$(j < "$hlog")"

printf '#!/bin/sh\nexit 3\n' > "$NOTIFY_HOOK"
eq "hook only: a failure is not delivered, no desktop" "1 0 0" "$(hook_case only 0)"
eq "hook both: a failed hook, the desktop counts" "0 1 0" "$(hook_case both 0)"
printf '#!/bin/sh\nexit 0\n' > "$NOTIFY_HOOK"
rc_is "hook: one that does not read a long text succeeds" 0 notify_hook normal t "$(head -c 100000 /dev/zero | tr '\0' x)"
printf '#!/bin/sh\nsleep 10\n' > "$NOTIFY_HOOK"
AAU_NOTIFY_HOOK_TIMEOUT=1; rc_is "hook: stopped after the time limit" 1 notify_hook normal t b; unset AAU_NOTIFY_HOOK_TIMEOUT

# through auto_notify: no desktop -> the hook, logged as sent; "only" never asks for buttons
printf '#!/bin/sh\necho "$2" >> "%s"\n' "$hlog" > "$NOTIFY_HOOK"
notify_send() { return 1; }
NT_ENABLED=yes; NT_LEVEL=on; NT_SUCCESS=yes; NT_WAITING=yes; NT_HOOK=fallback
rm -f "$STATE_DIR/notify.last" "$STATE_DIR/notifications.log"; : > "$hlog"
printf 'orphans=3\n' > "$AAU_STATUS"
auto_notify 0 >/dev/null
eq "auto_notify: the hook replaces a missing desktop" "sent|aau: notice" "$(cut -f3 "$STATE_DIR/notifications.log")|$(cat "$hlog")"
save_fn notify_has_actions; save_fn notify_wait_action
notify_has_actions() { return 0; }; notify_wait_action() { echo buttons >> "$hlog"; }
NT_HOOK=only; rm -f "$STATE_DIR/notify.last" "$STATE_DIR/notify.reminders"; : > "$hlog"
auto_notify 0 >/dev/null; wait
eq "auto_notify: only = no desktop buttons" "aau: notice" "$(cat "$hlog")"
rm -f "$NOTIFY_HOOK" "$STATE_DIR/notify.last" "$STATE_DIR/notify.reminders"; : > "$hlog"
auto_notify 0 >/dev/null; wait
eq "auto_notify: only without a hook file uses the desktop" "buttons" "$(cat "$hlog")"
# which button: a service run only where no answer is needed
save_fn notify_wait_action; save_fn notify_has_actions
notify_has_actions() { return 0; }
notify_wait_action() { printf '%s\n' "$*" | grep -oE '(update|run|status|logs)=' | paste -sd' ' - >> "$hlog"; }
button() { : > "$hlog"; rm -f "$STATE_DIR/notify.last" "$STATE_DIR/notify.reminders"; printf "$2" > "$AAU_STATUS"; auto_notify "$1" >/dev/null; wait; cat "$hlog"; }
NT_HOOK=fallback; NT_NEEDS=yes
eq "button: .pacnew leads to the tab Status" "status=" "$(button 0 'repo_updated=1\npacnew=1\n')"
eq "button: a question leads to the tab Status" "status=" "$(button 3 'stop=Proceed?\n')"
eq "button: a mirror pause is retried by the service" "status= update=" "$(button 3 'stop=Mirror check: x\n')"
eq "button: mirror pause and .pacnew: the tab Status only" "status=" "$(button 3 'stop=Mirror check: x\npacnew=1\n')"
eq "button: a failure can be retried" "status= update=" "$(button 1 '')"
restore_fn notify_has_actions; restore_fn notify_wait_action; restore_fn notify_send
unset -f button
unset -f stat desk hook_case
NT_HOOK=fallback

# a round whose user part was skipped does not forget what was reminded
(
  STATE_DIR=$TMPD/remskip; mkdir -p "$STATE_DIR"; NT_REMIND_SECONDS=604800; notify_log() { :; }
  round() {
    local NL_WAIT=$1; local -a NL=() WAIT_KEYS=()
    [ -z "$1" ] || NL=("${1%$'\n'}")
    notify_due_reminders 0; printf '%s' "${#WAIT_KEYS[@]}"; notify_record_reminders
  }
  round $'2 AUR waiting\n'; AAU_USER_SKIPPED=1; round ""; AAU_USER_SKIPPED=0; round $'2 AUR waiting\n'
  round ""; round $'2 AUR waiting\n'
) > "$TMPD/remskip-result" 2>&1
eq "reminders: a skipped user part keeps them" "10001" "$(cat "$TMPD/remskip-result")"
