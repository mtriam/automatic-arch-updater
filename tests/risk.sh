# tests/risk.sh - sourced by tests/run.sh after tests/config.sh: risk levels, what the menu shows, warnings, CLI checks
# shellcheck disable=SC1091
source src/config.sh
NO_COLOR=1 setup_colors
HAS_CHAOTIC=0
fresh() { reset_catalog; set_flags; RONLY=0; HAS_CHAOTIC=0; TABID=general; }
warn_has() { item_warn "$(idx_of "$2")"; case "$IW" in *"$3"*) ok ;; *) bad "item_warn: $1" "contains [$3]" "$IW" ;; esac; }

# ---- live match counts for smart-restart and AUR auto-build lists
systemctl() {
  [ "$*" = "list-units --type=service --state=active --no-legend --plain" ] || return 2
  printf '%s\n' 'sshd.service loaded active running SSH' 'docker.service loaded active running Docker' \
    'user@1000.service loaded active running User'
}
pacman() {
  [ "$*" = "-Qmq" ] || return 2
  printf '%s\n' regular-pkg foo-git other-git build-svn
}
list_match_cache_reset
list_match_count au.keep 'sshd docker* user@* no-such-service'
eq "list count: active services match exact names and globs" 3 "$LM_COUNT"
list_match_count au.allow 'not-active'
eq "list count: unmatched service name is zero" 0 "$LM_COUNT"
list_match_count ab.pkgs 'foo-git:strict regular-pkg build-svn gone'
eq "list count: checked, installed, buildable packages" "2 regular-pkg foo-git:strict" "$LM_COUNT $LM_NAMES"
setv au.allow 'sshd docker*'
i=$(idx_of au.allow); rowpill "$i"
eq "rowpill: service list shows matched/entry count" '[ 2/2    ]' "$PV"
list_summary "$i"
eq "list summary: service list reports active matches" '2/2 active services match: sshd docker*' "$LS"
i=$(idx_of ab.pkgs); setv ab.pkgs 'foo-git typo-git'
rowpill "$i"
eq "rowpill: AUR list shows matched/entry count" '‹ 1/2    ›' "$PV"
list_summary "$i"
eq "list summary: a name that is not installed is not counted" '1/2 installed foreign packages match: foo-git typo-git' "$LS"
fresh
setv au.keep "$SERVICES_KEEP_DEFAULT"; i=$(idx_of au.keep); list_summary "$i"
default_keep_count=$(awk '{print NF}' <<<"$SERVICES_KEEP_DEFAULT")
eq "list summary: built-in protected list reports active services and entries" \
  "the built-in list (3/$default_keep_count active services)" "$LS"
systemctl() { return 1; }
list_match_cache_reset; list_match_count au.allow '*'
eq "list count: failed live query is unknown, not zero" '?' "$LM_COUNT"
unset -f systemctl pacman

# ---- live preview of the list editor
systemctl() { printf '%s\n' 'sshd.service x' 'docker.service x' 'user@1000.service x'; }
pacman() { printf '%s\n' plain-bin foo-git bar-git; }
list_match_cache_reset
preview_update au.keep 'sshd docker* typo'
eq "preview: matched services of all" "2 of 3" "$PV_COUNT of $PV_TOTAL"
eq "preview: names" "sshd.service docker.service" "${PV_NAMES[*]}"
eq "preview: entry without a match" "typo" "$PV_NOHIT"
preview_update au.allow '*'; preview_lines au.allow 20 4 0
if [ "${#PVL[@]}" -le 4 ]; then ok; else bad "preview: never taller than the height" "<= 4" "${#PVL[@]}"; fi
preview_update au.keep 'sshd typo*'; preview_lines au.keep 60 10 0
eq "preview: header counts entries and services" "Matched: 1/2 entries · 1 of 3 active services" "${PVL[0]}"
eq "preview: matched names without .service" "sshd" "${PVL[1]}"
eq "preview: not matched entries (count + names)" "Not matched (1): typo*" "${PVL[3]}"
eq "preview: the rest of the services, without .service" "Other active services (2): docker user@1000" "${PVL[5]}"
eq "preview: not matched is red, the rest is dim" "[ 3 ] [ 5 ]" "[$PV_RED] [$PV_DIM]"
preview_update au.keep 'sshd docker user@*'; preview_lines au.keep 60 10 0
eq "preview: nothing unmatched, nothing left" "Matched: 3/3 entries · 3 of 3 active services|sshd docker user@1000" "$(printf '%s|' "${PVL[@]}" | sed 's/|$//' | tr -d '\n' | sed 's/sshd docker user@1000|*/sshd docker user@1000/')"
pacman() {
  case $1 in
    -Qmq) printf '%s\n' plain-bin foo-git bar-git ;;
    -Qq)  printf '%s\n' plain-bin foo-git bar-git chao ;;
    -Slq) printf '%s\n' chao not-installed ;;
  esac
}
HAS_CHAOTIC=1; list_match_cache_reset
preview_update ck.ignore 'foo-git chao typo'; preview_lines ck.ignore 60 10 0
eq "preview: ignore list matches foreign and chaotic-aur packages" "foo-git chao|typo" "${PV_NAMES[*]}|$PV_NOHIT"
eq "preview: ignore list header" "Matched: 2/3 entries · 3 foreign packages" "${PVL[0]}"
eq "preview: ignore list shows the other foreign packages" "Other foreign packages (2): plain-bin bar-git" "${PVL[5]}"
rc_is "preview: the ignore list has a preview" 0 preview_key ck.ignore
unset -f systemctl pacman
HAS_CHAOTIC=; list_match_cache_reset

# ---- a default config has nothing of high risk
reset_catalog; init_svc_item; setv svc.enable yes; set_flags; RONLY=0; HAS_CHAOTIC=0
risk_totals
eq "risk: a default config has no high-risk option" 0 "${RT[3]}"

# ---- the package checks are a risk only where there is something to check
fresh; i=$(idx_of ck.chaotic)
HAS_CHAOTIC=1; risk_of "$i"; eq "risk: ck.chaotic=no is medium when chaotic-aur is configured" 2 "$RISK"
HAS_CHAOTIC=0; risk_of "$i"; eq "risk: ck.chaotic=no is harmless without chaotic-aur" 0 "$RISK"
aur-scan() { :; }   # an installed scanner, whatever this machine has
setv ck.scan no; setv ck.atoll no; setv ck.vaur no
i=$(idx_of ck.scan); risk_of "$i"; eq "risk: ck.scan=no is harmless while AUR is off" 0 "$RISK"
setv aur.master yes; set_flags; risk_of "$i"; eq "risk: ck.scan=no is medium once AUR is on" 2 "$RISK"
i=$(idx_of ck.vaur); risk_of "$i" no;  eq "risk: ck.vaur=no is medium once AUR is on" 2 "$RISK"
risk_of "$i" yes; eq "risk: ck.vaur=yes is safe" 0 "$RISK"
i=$(idx_of ck.atoll); risk_of "$i"; eq "risk: ck.atoll=no is low once AUR is on" 1 "$RISK"
i=$(idx_of opt.hm); risk_of "$i" yes; eq "risk: enabling the mirror health check is safe" 0 "$RISK"
i=$(idx_of ck.scan)
if [[ ${DE[i]} == *aur-scanner* && ${DE[i]} == *"paru -S aur-scanner"* && ${DE[i]} == *"https://github.com/KiefStudioMA/ks-aur-scanner"* && ${DE[i]} == *aur-scan* ]]; then
  ok
else
  bad "catalog: scanner install and project details" "package, command, install command and project URL" "${DE[i]}"
fi
wrap_to 30 "First sentence. Second sentence."
eq "description wrapping: start a new line after a complete sentence" "First sentence.|Second sentence." "$(printf '%s\n' "${WL[@]}" | paste -sd '|')"
i=$(idx_of svc.enable); pane_lines "$i" 80
case "$(printf '%s\n' "${PANE[@]}")" in *'Question: "aau setting"'*) bad "description pane: hide generic setting prompt" "no generic prompt" "generic prompt shown" ;; *) ok ;; esac
pane_text=$(printf '%s\n' "${PANE[@]}")
if [[ $pane_text == *'yes on   no off'* && $pane_text != *'an option of aau, not a question'* ]]; then
  ok
else
  bad "description pane: hide generic option annotation" "yes/no hint without annotation" "$pane_text"
fi
i=$(idx_of pm.install); pane_lines "$i" 80
case "$(printf '%s\n' "${PANE[@]}")" in *'Question: "Proceed with installation?"'*) ok ;; *) bad "description pane: keep real prompt" 'Question: "Proceed with installation?"' "$(printf '%s\n' "${PANE[@]}")" ;; esac
plain_pane() { printf '%s\n' "${PANE[@]}" | sed -E $'s/\033\\[[0-9;]*m//g'; }
for key in hm.partial hm.none hm.api; do
  i=$(idx_of "$key"); COL=0; pane_lines "$i" 80; pane_text=$(plain_pane)
  [[ $pane_text == *"go (G) continue"* && $pane_text == *"warn (V) continue + warning"* &&
     $pane_text == *"ask (A) decide"* && $pane_text == *"stop (S) do not start (any hm report, not per repo)"* ]] ||
    bad "description pane: full manual mirror outcomes ($key)" "go/warn/ask/stop and shortcuts" "$pane_text"
  COL=1; pane_lines "$i" 80; pane_text=$(plain_pane)
  [[ $pane_text == *"go (G) continue"* && $pane_text == *"warn (V) continue + warning"* &&
     $pane_text == *"stop (S) pause + notify (any hm report, not per repo)"* ]] ||
    bad "description pane: full automatic mirror outcomes ($key)" "go/warn/stop and shortcuts" "$pane_text"
done
COL=0
tput() { :; }
i=$(idx_of opt.mouse); unset AAU_CONFIG_MOUSE
V[i]=yes; pane_mouse=$(scr_enter)
[[ $pane_mouse == *$'\e[?1000h\e[?1006h'* ]] && ok || bad "config mouse: enabled by default" "mouse reporting enabled" "not enabled"
V[i]=no; pane_mouse=$(scr_enter)
[[ $pane_mouse != *$'\e[?1000h\e[?1006h'* ]] && ok || bad "config mouse: can be disabled" "mouse reporting disabled" "still enabled"
V[i]=yes; AAU_CONFIG_MOUSE=0; pane_mouse=$(scr_enter)
[[ $pane_mouse != *$'\e[?1000h\e[?1006h'* ]] && ok || bad "config mouse: environment override can disable it" "mouse reporting disabled" "still enabled"
unset AAU_CONFIG_MOUSE
unset -f tput

# ---- what the menu shows
fresh
rc_is "menu: AUR items are hidden while AUR support is off" 1 item_shown "$(idx_of pr.noreview)"
setv aur.master yes; set_flags
rc_is "menu: AUR items are shown once AUR support is on" 0 item_shown "$(idx_of pr.noreview)"
TABID=service
rc_is "menu: auto-build lists are hidden while auto-build is off" 1 item_shown "$(idx_of ab.pkgs)"
setv ab.enable yes; set_flags
rc_is "menu: auto-build lists are shown with auto-build on" 0 item_shown "$(idx_of ab.pkgs)"
TABID=general
rc_is "menu: notification master switch is shown for service" 0 item_shown "$(idx_of nt.enable)"
rc_is "menu: notification settings are shown by default" 0 item_shown "$(idx_of nt.level)"
rc_is "menu: notification settings are nested under their master switch" 0 item_nested "$(idx_of nt.level)"
rc_is "menu: notification master switch is not nested" 1 item_nested "$(idx_of nt.enable)"
setv nt.enable no; set_flags
rc_is "menu: notification details hide while notifications are off" 1 item_shown "$(idx_of nt.level)"
setv nt.enable yes; set_flags
TABID=service
rc_is "menu: auto-build options are nested under auto-build" 0 item_nested "$(idx_of ab.pkgs)"
TABID=general
rc_is "menu: manual AUR options are nested under AUR updates" 0 item_nested "$(idx_of pr.noreview)"
rc_is "menu: advanced AUR questions are not nested without their switch" 1 item_nested "$(idx_of pr.cacheall)"
i=$(idx_of nt.enable); risk_of "$i" no; eq "risk: silencing all service notifications is medium" 2 "$RISK"
setv au.reboot no warn; setv nt.reboot no; set_flags
item_warn "$(idx_of nt.reboot)"
case "$IW" in *"reboot-needed notices are hidden"*) ok ;; *) bad "item_warn: hidden reboot notification" "warns" "$IW" ;; esac
fresh; init_svc_item; setv nt.needs no; set_flags
item_warn "$(idx_of nt.needs)"
case "$IW" in *"stops the service"*) ok ;; *) bad "item_warn: hidden needs-you notification" "warns" "$IW" ;; esac
fresh; setv au.cache no; set_flags
rc_is "menu: versions to keep are always shown (General)" 0 item_shown "$(idx_of au.keepn)"
tab_count() { local t r n=0; for t in "${TAB_IDS[@]}"; do TABID=$t; build_rows; for r in "${ITEMROWS[@]}"; do [ "${RREF[r]}" = "$1" ] && n=$((n + 1)); done; done; echo "$n"; }
eq "menu: notifications tab follows Service" "service notifications" "${TAB_IDS[1]} ${TAB_IDS[2]}"
eq "menu: notification keys appear only on Notifications tab" 1 "$(tab_count "$(idx_of nt.enable)")"
eq "menu: desktop settings appear only on General" 1 "$(tab_count "$(idx_of desk.aau)")"
eq "menu: config, logs and tray settings each appear only once" 1 "$(tab_count "$(idx_of desk.config)")"
eq "menu: logs and tray settings each appear only once" 1 "$(tab_count "$(idx_of desk.logs)")"
eq "menu: tray autostart setting appears only once" 1 "$(tab_count "$(idx_of desk.tray)")"
fresh; setv svc.enable no; set_flags; tabs_visible
case " ${TABLIST[*]} " in *" notifications "*) bad "menu: Notifications tab hidden with service off" hidden "${TABLIST[*]}" ;; *) ok ;; esac
fresh
DESK_TEST="$TMPD/desktop"; mkdir -p "$DESK_TEST/templates"
cp data/aau.desktop data/aau-config.desktop data/aau-logs.desktop data/aau-tray.desktop "$DESK_TEST/templates/"
save_fn as_root
as_root() { "$@"; }
sdt() { sync_desktop_entries_at "$DESK_TEST/templates" "$DESK_TEST/over" "$DESK_TEST/apps" "$DESK_TEST/autostart" 2>/dev/null; }
setv desk.aau yes; setv desk.config no; setv desk.logs yes; setv desk.tray no
sdt
[ -f "$DESK_TEST/apps/aau.desktop" ] && ok || bad "desktop sync: a missing packaged launcher is put back" present missing
[ -f "$DESK_TEST/apps/aau-config.desktop" ] && ok || bad "desktop sync: the packaged launcher stays when switched off" present missing
[ -f "$DESK_TEST/autostart/aau-tray.desktop" ] && ok || bad "desktop sync: the packaged tray entry stays when switched off" present missing
[ ! -e "$DESK_TEST/over/aau.desktop" ] && ok || bad "desktop sync: no override for a launcher that is on" absent present
if grep -qx 'Hidden=true' "$DESK_TEST/over/aau-config.desktop" 2>/dev/null \
   && grep -qx 'X-AAU-Override=true' "$DESK_TEST/over/aau-config.desktop"; then ok
else bad "desktop sync: a launcher that is off is hidden by an override" "Hidden=true + marker" missing; fi
[ ! -e "$DESK_TEST/over/aau-tray.desktop" ] && ok || bad "desktop sync: the tray hides itself, no override for it" absent present
printf '[Desktop Entry]\nName=mine\n' > "$DESK_TEST/over/aau-logs.desktop"
setv desk.logs no
sdt
grep -qx 'Name=mine' "$DESK_TEST/over/aau-logs.desktop" && ok || bad "desktop sync: a file that is not ours is left alone" "Name=mine" overwritten
setv desk.config yes
sdt
[ ! -e "$DESK_TEST/over/aau-config.desktop" ] && ok || bad "desktop sync: switching a launcher on removes our override" absent present
setv desk.logs yes
sdt
grep -qx 'Name=mine' "$DESK_TEST/over/aau-logs.desktop" && ok || bad "desktop sync: switching on does not remove a file that is not ours" "Name=mine" removed
restore_fn as_root
eq "menu: versions to keep are on exactly one tab" 1 "$(tab_count "$(idx_of au.keepn)")"
eq "menu: ... and it is General" "general" "$(TABID=general; build_rows; for r in "${ITEMROWS[@]}"; do [ "${RREF[r]}" = "$(idx_of au.keepn)" ] && echo general; done)"
fresh; setv au.services smart; set_flags
for key in au.keep au.allow; do
  eq "menu: $key is on exactly one tab" 1 "$(tab_count "$(idx_of "$key")")"
  eq "menu: $key is in General" "general" "$(TABID=general; build_rows; for r in "${ITEMROWS[@]}"; do [ "${RREF[r]}" = "$(idx_of "$key")" ] && echo general; done)"
done

fresh; i=$(idx_of au.allow)
risk_of "$i" "";    eq "risk: no exceptions" 0 "$RISK"
risk_of "$i" "gdm"; eq "risk: an exception" 1 "$RISK"
risk_of "$i" "*";   eq "risk: exception * is high" 3 "$RISK"

# ---- options that follow other options
fresh; setv au.orphans yes; sync_orphans "ask|"
eq "sync_orphans: orphans=yes forces pm.remove=yes" "yes|" "$(getv pm.remove)"
fresh; setv aur.master yes; set_flags; i=$(idx_of pr.noreview)
risk_of "$i" no;  eq "risk: AUR with review" 0 "$RISK"
risk_of "$i" yes; eq "risk: AUR without review is high" 3 "$RISK"
risk_header; if [[ $RHDR == *"manual: "* ]]; then bad "risk header: no manual note with review" "none" "$RHDR"; else ok; fi
setv pr.noreview yes; set_flags; risk_header
if [[ $RHDR == *"manual: HIGH"* ]]; then ok; else bad "risk header: manual note" "manual: HIGH" "$RHDR"; fi

# ---- conflicts and missing programs
fresh; item_warn "$(idx_of ck.scan)"
eq "item_warn: nothing to say on a default config" "" "$IW"
fresh; setv aur.master yes; setv ab.enable yes; set_flags
warn_has "nothing checked" ab.enable "no package is checked"
setv ab.pkgs "foo-svn"; warn_has "unsupported VCS package" ab.pkgs "only -git VCS"
fresh; setv aur.master yes; setv ab.enable yes; setv ab.pkgs foo; VS[$(idx_of aur.enable)]=no; set_flags
warn_has "auto-build with AUR off in the service" aur.enable "AUR is off in the service"
fresh; setv aur.master yes; setv ck.scan no; setv ck.atoll no; setv ck.vaur no; set_flags
warn_has "both checks off" ck.scan "does nothing"

# ---- dirty counter, search, sections
reset_catalog; snap_take; setv au.cache no; setv au.orphans yes; dirty_check
eq "dirty_check: counts the changed values" "1 2" "$DIRTY $NMOD"
fresh; tabs_visible; find_collect "orphan"
case " ${FOUND[*]} " in *" manual $(idx_of au.orphans) "*) ok ;; *) bad "find_collect: finds the orphans option on the Manual tab" "contains [manual $(idx_of au.orphans)]" "${FOUND[*]}" ;; esac
fresh; TABID=manual; build_rows; CUR=0; sec_jump 1
eq "sec_jump: the next section starts with its first item" "$(idx_of hm.partial)" "${RREF[${ITEMROWS[CUR]}]}"
TABID=general; build_rows

# ---- values accepted by --set
fresh
rc_is "cli_valid: yes for pm.install" 0 cli_valid "$(idx_of pm.install)" 0 yes
rc_is "cli_valid: junk for pm.install" 1 cli_valid "$(idx_of pm.install)" 0 maybe
rc_is "cli_valid: stop in the service column" 0 cli_valid "$(idx_of pm.install)" 1 stop
rc_is "cli_valid: ask is not a service value (cli_set maps it to stop)" 1 cli_valid "$(idx_of pm.install)" 1 ask
rc_is "cli_valid: interval" 0 cli_valid "$(idx_of svc.every)" 0 30m
rc_is "cli_valid: interval too short" 1 cli_valid "$(idx_of svc.every)" 0 10s
rc_is "cli_valid: cooldown" 0 cli_valid "$(idx_of ab.cooldown)" 0 7
rc_is "cli_valid: cooldown junk" 1 cli_valid "$(idx_of ab.cooldown)" 0 x
rc_is "cli_valid: cache versions to keep" 0 cli_valid "$(idx_of au.keepn)" 0 5
rc_is "cli_valid: cache versions: 0 is refused" 1 cli_valid "$(idx_of au.keepn)" 0 0
rc_is "cli_valid: cache versions: 100 is refused" 1 cli_valid "$(idx_of au.keepn)" 0 100
rc_is "cli_valid: cache versions: junk" 1 cli_valid "$(idx_of au.keepn)" 0 x
rc_is "cli_valid: notification level" 0 cli_valid "$(idx_of nt.level)" 0 alert
rc_is "cli_valid: notification warning limit" 0 cli_valid "$(idx_of nt.warnmax)" 0 20
rc_is "cli_valid: notification warning limit out of range" 1 cli_valid "$(idx_of nt.warnmax)" 0 21
rc_is "cli_valid: stale alert can be disabled" 0 cli_valid "$(idx_of nt.stale)" 0 0
rc_is "cli_valid: notification repeat interval" 0 cli_valid "$(idx_of nt.repeat)" 0 6h
rc_is "cli_valid: notification repeat too short" 1 cli_valid "$(idx_of nt.repeat)" 0 5s
rc_is "cli_valid: svc.enable is not a config value" 1 cli_valid "$(idx_of svc.enable)" 0 yes
rc_is "cli_valid: unsafe list" 1 cli_valid "$(idx_of ab.pkgs)" 0 'a;b'
eq "cli_get: a value" "yes" "$(cli_get pm.install)"
rc_is "cli_get: unknown key" 1 cli_get no.such.key

# ---- chaotic-aur detection
printf '[core]\n[chaotic-aur]\nInclude = x\n' > "$TMPD/pc1"; printf '[core]\n' > "$TMPD/pc2"
hc() { ( unset HAS_CHAOTIC; AAU_PACMAN_CONF=$1; has_chaotic ); }
rc_is "has_chaotic: repository present" 0 hc "$TMPD/pc1"
rc_is "has_chaotic: repository absent" 1 hc "$TMPD/pc2"
fresh; HAS_CHAOTIC=1; detect_defaults
eq "detect_defaults: chaotic-aur switches the check on" "yes|" "$(getv ck.chaotic)"
HAS_CHAOTIC=0
reset_catalog; set_flags; TABID=general

# ---- redundant notification settings
fresh; setv nt.level alert; setv nt.success no; set_flags
warn_has "success=no at level alert" nt.success "redundant at level alert"
warn_has "level alert with success=no" nt.level "redundant at level alert"
fresh; setv nt.level on; setv nt.success no; set_flags
item_warn "$(idx_of nt.success)"
eq "item_warn: success=no at level on is not redundant" "" "$IW"
reset_catalog; set_flags; TABID=general

# ---- idle options (greyed out, still working)
fresh; setv aur.master yes; setv ck.chaotic yes; set_flags
AURCK_SCAN_BIN=sh; HAS_CHAOTIC_PKGS=0; HAS_AUR_PKGS=0
item_idle "$(idx_of ck.chaotic)"; eq "idle: ck.chaotic without chaotic-aur packages" 1 "${IDLE:+1}"
item_idle "$(idx_of ck.scan)";    eq "idle: ck.scan with nothing to check" 1 "${IDLE:+1}"
item_idle "$(idx_of ck.atoll)";   eq "idle: ck.atoll with nothing to check" 1 "${IDLE:+1}"
HAS_AUR_PKGS=1
item_idle "$(idx_of ck.scan)";    eq "idle: ck.scan with AUR packages is active" "" "${IDLE:+1}"
item_idle "$(idx_of ck.chaotic)"; eq "idle: ck.chaotic stays idle without chaotic-aur packages" 1 "${IDLE:+1}"
HAS_AUR_PKGS=0; HAS_CHAOTIC_PKGS=1
item_idle "$(idx_of ck.chaotic)"; eq "idle: ck.chaotic with chaotic-aur packages is active" "" "${IDLE:+1}"
item_idle "$(idx_of ck.atoll)";   eq "idle: ck.atoll with checked chaotic-aur packages is active" "" "${IDLE:+1}"
setv ck.chaotic no; set_flags
item_idle "$(idx_of ck.atoll)";   eq "idle: chaotic-aur packages that are not checked do not count" 1 "${IDLE:+1}"
unset HAS_CHAOTIC_PKGS HAS_AUR_PKGS

# ---- recommended service value of pacnew
reset_catalog; init_svc_item
eq "recommended (service): pacnew is notify" notify "${SD[$(idx_of au.pacnew)]}"
eq "recommended (service): orphans is notify" notify "${SD[$(idx_of au.orphans)]}"
reset_catalog; set_flags; TABID=general

# ---- idle: missing scanner, AUR updates without AUR packages
fresh; setv aur.master yes; set_flags
HAS_AUR_PKGS=1; HAS_CHAOTIC_PKGS=0
AURCK_SCAN_BIN=no-such-scanner-xyz
item_idle "$(idx_of ck.scan)";  eq "idle: ck.scan without the scanner installed" 1 "${IDLE:+1}"
item_idle "$(idx_of ck.atoll)"; eq "idle: ck.atoll does not depend on the scanner" "" "${IDLE:+1}"
AURCK_SCAN_BIN=sh
item_idle "$(idx_of ck.scan)";  eq "idle: ck.scan with the scanner installed" "" "${IDLE:+1}"
item_idle "$(idx_of aur.enable)"; eq "idle: aur.enable with AUR packages" "" "${IDLE:+1}"
HAS_AUR_PKGS=0
item_idle "$(idx_of aur.enable)"; eq "idle: aur.enable without AUR packages" 1 "${IDLE:+1}"
unset HAS_CHAOTIC_PKGS HAS_AUR_PKGS AURCK_SCAN_BIN
reset_catalog; set_flags; TABID=general

# ---- text editor: helpers and validation
EB="foo bar baz"; EP=11; edit_delword
eq "edit_delword: the last word goes" "foo bar |8" "$EB|$EP"
edit_delword
eq "edit_delword: trailing space and the word before" "foo |4" "$EB|$EP"
EB="abc def"; EP=2; edit_delword
eq "edit_delword: cursor inside the first word" "c def|0" "$EB|$EP"
EB="abc"; EP=1; edit_insert X
eq "edit_insert: in the middle" "aXbc|2" "$EB|$EP"
edit_backspace
eq "edit_backspace" "abc|1" "$EB|$EP"
EB="abc"; EP=0; edit_backspace
eq "edit_backspace at the start does nothing" "abc|0" "$EB|$EP"
EB="abc"; EP=1; edit_delete
eq "edit_delete" "ac|1" "$EB|$EP"
EB="ab"; EP=2; edit_delete
eq "edit_delete at the end does nothing" "ab|2" "$EB|$EP"
reset_catalog
tc() { text_check "$(idx_of "$1")" "$2"; printf '%s' "${TERR:+bad}"; }
eq "text_check: interval ok" "" "$(tc svc.every 30m)"
eq "text_check: interval too short" "bad" "$(tc svc.every 10s)"
eq "text_check: cooldown ok" "" "$(tc ab.cooldown 7)"
eq "text_check: cooldown junk" "bad" "$(tc ab.cooldown x)"
eq "text_check: versions 0" "bad" "$(tc au.keepn 0)"
eq "text_check: versions 99" "" "$(tc au.keepn 99)"
eq "text_check: warning lines 21" "bad" "$(tc nt.warnmax 21)"
eq "text_check: stale 0 (off)" "" "$(tc nt.stale 0)"
eq "text_check: stale without a unit" "bad" "$(tc nt.stale 72)"
eq "text_check: repeat 5s" "bad" "$(tc nt.repeat 5s)"
eq "text_check: protected services cannot be empty" "bad" "$(tc au.keep "")"
eq "text_check: an ignore list can be empty" "" "$(tc ck.ignore "")"
reset_catalog; set_flags; TABID=general

# ---- service values of orphans / pacnew: notify, no silent, orphans never stop
fresh
eq "sopts_of: orphans = yes no notify (no stop)" "yes no notify" "$(sopts_of "$(idx_of au.orphans)")"
eq "sopts_of: news = stop warn skip" "stop warn skip" "$(sopts_of "$(idx_of au.news)")"
eq "sopts_of: pacnew = notify stop no" "notify stop no" "$(sopts_of "$(idx_of au.pacnew)")"
fresh; setv au.orphans ask notify; setv nt.waiting no; set_flags
warn_has "notify while waiting items are off" au.orphans "never shown"
fresh; setv au.orphans ask no; setv nt.waiting no; set_flags
item_warn "$(idx_of au.orphans)"
eq "item_warn: no (silent) with waiting items off is consistent" "" "$IW"
reset_catalog; set_flags; TABID=general

# ---- left / right on numbers and the repeat interval
sv() { step_value "$1" "$2" "$3"; printf '%s' "$SV"; }
eq "step: warnings +1 / max" "5 20" "$(sv nt.warnmax 4 1) $(sv nt.warnmax 20 1)"
eq "step: versions min" "1" "$(sv au.keepn 1 -1)"
eq "step: stale up" "1m 2h 4d 30d" "$(for v in 0 1h 3d 30d; do sv nt.stale "$v" 1; echo; done | j)"
eq "step: stale down" "0 0 12h" "$(for v in 0 1m 1d; do sv nt.stale "$v" -1; echo; done | j)"
eq "step: repeat" "2d 12h 30d 1m" "$(sv nt.repeat 1d 1) $(sv nt.repeat 1d -1) $(sv nt.repeat 30d 1) $(sv nt.repeat 1m -1)"
eq "step: repeat from a custom value" "2h 1h" "$(sv nt.repeat 90m 1) $(sv nt.repeat 90m -1)"

# ---- popup wrapping
PL=(); popup_wrap 10 "  aaa bbb ccc ddd"
eq "popup_wrap: keeps the indent" "  aaa bbb|  ccc ddd" "$(printf '%s|' "${PL[@]}" | sed 's/|$//')"
PL=(); popup_wrap 4 "abcdefghij"
eq "popup_wrap: cuts a long word" "abcd|efgh|ij" "$(printf '%s|' "${PL[@]}" | sed 's/|$//')"

# ---- "If news check fails" is idle while the service skips the news
fresh; VS[$(idx_of au.news)]=skip
item_idle "$(idx_of au.newsfail)"; eq "idle: newsfail while news is skip" 1 "${IDLE:+1}"
VS[$(idx_of au.news)]=stop
item_idle "$(idx_of au.newsfail)"; eq "idle: newsfail while news stops" "" "${IDLE:+1}"
reset_catalog; set_flags; TABID=general

# ---- risk follows the safeguards that are active
rk() { risk_of "$(idx_of "$1")" "${2-$(getv "$1" | cut -d'|' -f1)}"; }
fresh; setv aur.master yes; setv ab.enable yes; setv ck.scan yes; setv ab.source aur; setv ab.pkgs foo-git; set_flags
rk ab.pkgs; eq "risk: -git with scan and cooldown is medium" 2 "$RISK"
setv ab.pkgs foo-git:relaxed; rk ab.pkgs; eq "risk: relaxed -git is high" 3 "$RISK"
setv ab.pkgs foo-git; setv ab.cooldown 0
rk ab.pkgs; eq "risk: -git without a cooldown is high" 3 "$RISK"
rk ab.cooldown; eq "risk: cooldown 0 is medium" 2 "$RISK"
setv ab.cooldown 3; setv ck.ignore "foo-*"
rk ab.pkgs; eq "risk: -git excluded from the scan is high" 3 "$RISK"
rk ab.enable; eq "risk: the auto-build switch follows its worst package" 3 "$RISK"
setv ck.ignore ""; setv ck.scan no
rk ab.pkgs; eq "risk: -git without the scan is high" 3 "$RISK"
fresh; init_svc_item; COL=1; VS[$(idx_of au.news)]=stop
rk pm.install yes; eq "risk: unattended install with news on stop is low" 1 "$RISK"
VS[$(idx_of au.news)]=skip
rk pm.install yes; eq "risk: unattended install with news skipped is medium" 2 "$RISK"
VS[$(idx_of au.news)]=warn
rk pm.install yes; eq "risk: unattended install with news on warn is medium" 2 "$RISK"
rk au.news warn; eq "risk: news on warn is low" 1 "$RISK"
COL=0; unset -f rk
reset_catalog; set_flags; TABID=general

# ---- the auto-build counts once in the header
fresh; setv aur.master yes; setv ab.enable yes; setv ck.scan yes; setv ab.source aur; setv ab.pkgs "bar foo-git:relaxed"; set_flags
risk_totals; eq "risk totals: a high list counts once" 1 "${RT[3]}"
setv ab.pkgs bar; risk_totals; eq "risk totals: no high left without it" 0 "${RT[3]}"
reset_catalog; set_flags; TABID=general

# ---- ab.pkgs (Packages to build, a mode per package)
fresh; setv aur.master yes; setv ab.enable yes; set_flags
i=$(idx_of ab.pkgs)
TABID=service
rc_is "menu: ab.pkgs is shown with auto-build on" 0 item_shown "$i"
rc_is "menu: ab.pkgs is nested under auto-build" 0 item_nested "$i"
TABID=general
rc_is "cli_valid: ab.pkgs modes" 0 cli_valid "$i" 0 "a b:strict c-git:relaxed"
rc_is "cli_valid: ab.pkgs unknown mode" 1 cli_valid "$i" 0 "a:bogus"
rc_is "cli_valid: ab.pkgs pattern" 1 cli_valid "$i" 0 "foo-*"
eq "ab.pkgs: modes and a double entry" "strict normal relaxed -" \
  "$(for n in a b c d; do ab_mode_in "$n" "a:relaxed a:strict b c:relaxed" || AM=-; printf '%s ' "$AM"; done | sed 's/ $//')"
pacman() { [ "$*" = "-Qmq" ] || return 2; printf '%s\n' foo-a foo-git bar old-svn; }
eq "migration: patterns become installed packages with the old mode" "foo-a:strict gone:strict foo-git:strict" \
  "$(ab_migrate 'foo-* gone old-svn x-git' 'foo* bar' strict)"
eq "migration: normal has no suffix" "bar" "$(ab_migrate bar '' normal)"
unset -f pacman
setv ab.enable no; set_flags
TABID=service
rc_is "menu: ab.pkgs is hidden while auto-build is off" 1 item_shown "$i"
TABID=general
reset_catalog; set_flags; TABID=general

# ---- "when to build": memory and CPU gates of the auto-build
fresh; set_flags
rc_is "when to build: hidden while auto-build is off" 1 item_shown "$(idx_of ab.cpuwait)"
fresh; setv aur.master yes; setv ab.enable yes; set_flags
for key in ab.minmem ab.cpuwait ab.cpucore ab.cputotal ab.cpuwin ab.retry; do
  rc_is "when to build: $key is shown with auto-build on" 0 item_shown "$(idx_of "$key")"
  eq "when to build: $key is on exactly one tab" 1 "$(tab_count "$(idx_of "$key")")"
done
TABID=general; build_rows
eq "when to build: the section follows the auto-build section" "service.autobuild service.autowhen" \
   "$(TABID=service; build_rows; for r in "${!RTYPE[@]}"; do [ "${RTYPE[r]}" = h ] && printf '%s\n' "${RREF[r]}"; done | grep -E 'autobuild|autowhen' | j)"
eq "when to build: defaults" "3| no| 80| 40| 5| 5|" \
   "$(getv ab.minmem) $(getv ab.cpuwait | cut -d'|' -f1)| $(getv ab.cpucore) $(getv ab.cputotal) $(getv ab.cpuwin) $(getv ab.retry)"
rc_is "menu: memory limit is not nested" 1 item_nested "$(idx_of ab.minmem)"
rc_is "menu: CPU switch is not nested" 1 item_nested "$(idx_of ab.cpuwait)"
rc_is "menu: retry interval is not nested" 1 item_nested "$(idx_of ab.retry)"
for key in ab.cpucore ab.cputotal ab.cpuwin; do
  rc_is "menu: $key is nested under the CPU switch" 0 item_nested "$(idx_of "$key")"
  item_idle "$(idx_of "$key")"; eq "idle: $key while the CPU switch is no" 1 "${IDLE:+1}"
done
setv ab.cpuwait yes
item_idle "$(idx_of ab.cpucore)"; eq "idle: ab.cpucore with the CPU switch on" "" "${IDLE:+1}"
setv ab.cpucore 0; setv ab.cputotal 0
item_warn "$(idx_of ab.cpuwait)"
case "$IW" in *"Both CPU limits are 0"*) ok ;; *) bad "item_warn: both CPU limits 0" "warns" "$IW" ;; esac
fresh
rc_is "cli_valid: memory 128" 0 cli_valid "$(idx_of ab.minmem)" 0 128
rc_is "cli_valid: memory 129" 1 cli_valid "$(idx_of ab.minmem)" 0 129
rc_is "cli_valid: CPU limit 100" 0 cli_valid "$(idx_of ab.cpucore)" 0 100
rc_is "cli_valid: CPU limit 101" 1 cli_valid "$(idx_of ab.cputotal)" 0 101
rc_is "cli_valid: measuring time 0" 1 cli_valid "$(idx_of ab.cpuwin)" 0 0
rc_is "cli_valid: measuring time 60" 0 cli_valid "$(idx_of ab.cpuwin)" 0 60
rc_is "cli_valid: retry 5" 0 cli_valid "$(idx_of ab.retry)" 0 5
rc_is "cli_valid: retry 0" 1 cli_valid "$(idx_of ab.retry)" 0 0
rc_is "cli_valid: the CPU switch takes yes/no" 0 cli_valid "$(idx_of ab.cpuwait)" 0 yes
eq "text_check: memory ok" "" "$(tc ab.minmem 8)"
eq "text_check: CPU limit 101" "bad" "$(tc ab.cpucore 101)"
eq "text_check: measuring time x" "bad" "$(tc ab.cpuwin x)"
eq "text_check: retry 1000" "bad" "$(tc ab.retry 1000)"
eq "step: CPU limit +5 / -5" "85 75" "$(sv ab.cpucore 80 1) $(sv ab.cpucore 80 -1)"
eq "step: CPU limit stays in 0-100" "100 0" "$(sv ab.cputotal 100 1) $(sv ab.cputotal 0 -1)"
eq "step: memory" "4 128" "$(sv ab.minmem 3 1) $(sv ab.minmem 128 1)"
eq "step: measuring time stays in 1-60" "4 1 60" "$(sv ab.cpuwin 5 -1) $(sv ab.cpuwin 1 -1) $(sv ab.cpuwin 60 1)"
eq "step: retry in 5 minute steps, at least 1" "10 1" "$(sv ab.retry 5 1) $(sv ab.retry 5 -1)"
eq "apply_opts: the when-to-build settings reach the engine" "1 70 40 5 4 5" \
   "$( fresh; setv ab.cpuwait yes; setv ab.cpucore 70; setv ab.minmem 4; apply_opts; echo "$AAU_AB_CPUWAIT $AAU_AB_CPU_CORE $AAU_AB_CPU_TOTAL $AAU_AB_CPU_WIN $AAU_AB_MEM_GB $AAU_AB_RETRY" )"
reset_catalog; set_flags; TABID=general

# ---- power conditions (when to update / when to build)
fresh; setv aur.master yes; setv ab.enable yes; set_flags
for key in up.ac up.minbat ab.ac ab.minbat; do
  eq "power: $key is on exactly one tab" 1 "$(tab_count "$(idx_of "$key")")"
done
eq "power: defaults" "no| 30| no| 40|" "$(getv up.ac) $(getv up.minbat) $(getv ab.ac) $(getv ab.minbat)"
item_idle "$(idx_of ab.minbat)"; eq "idle: build battery threshold applies by default" "" "$IDLE"
setv ab.ac yes
item_idle "$(idx_of ab.minbat)"; eq "idle: build battery threshold is dimmed when AC is required" '"Build only on AC power" is yes' "$IDLE"
item_idle "$(idx_of up.minbat)"; eq "idle: build AC setting does not dim the update threshold" "" "$IDLE"
setv ab.ac no
item_idle "$(idx_of ab.minbat)"; eq "idle: build battery threshold applies again when AC is optional" "" "$IDLE"
setv up.ac yes
item_idle "$(idx_of up.minbat)"; eq "idle: update battery threshold is dimmed when AC is required" '"Update only on AC power" is yes' "$IDLE"
item_idle "$(idx_of ab.minbat)"; eq "idle: update AC setting does not dim the build threshold" "" "$IDLE"
setv up.ac no
item_idle "$(idx_of up.minbat)"; eq "idle: update battery threshold applies again when AC is optional" "" "$IDLE"
rc_is "cli_valid: update battery limit 100" 0 cli_valid "$(idx_of up.minbat)" 0 100
rc_is "cli_valid: update battery limit 101" 1 cli_valid "$(idx_of up.minbat)" 0 101
rc_is "cli_valid: build AC switch takes yes/no" 0 cli_valid "$(idx_of ab.ac)" 0 no
eq "text_check: battery limit junk" "bad" "$(tc ab.minbat x)"
eq "step: battery limit +5 / -5" "35 25" "$(sv up.minbat 30 1) $(sv up.minbat 30 -1)"
eq "apply_opts: the power settings reach the engine" "1 25 0 50" \
   "$( fresh; setv up.ac yes; setv up.minbat 25; setv ab.ac no; setv ab.minbat 50; apply_opts; echo "$AAU_UP_AC $AAU_UP_MINBAT $AAU_AB_AC $AAU_AB_MINBAT" )"
reset_catalog; set_flags; TABID=general

# ---- ab.prio / ab.timeout (priority and time limit of the automatic build)
eq "ab.prio: default is idle" "idle|" "$(getv ab.prio)"
eq "ab.prio: allowed values" "idle low normal" "$(opts_of "$(idx_of ab.prio)")"
eq "ab.timeout: default is 2 hours" "2" "$(getv ab.timeout | cut -d'|' -f1)"
rc_is "cli_valid: time limit 24" 0 cli_valid "$(idx_of ab.timeout)" 0 24
rc_is "cli_valid: time limit 0" 1 cli_valid "$(idx_of ab.timeout)" 0 0
rc_is "cli_valid: time limit 25" 1 cli_valid "$(idx_of ab.timeout)" 0 25
eq "apply_opts: priority and limit" "low 5" \
   "$( fresh; setv ab.prio low; setv ab.timeout 5; apply_opts; echo "$AAU_AB_PRIO $AAU_AB_TIMEOUT_H" )"
run_prio() { ( ab_sandbox() { AB_UNIT=(); }; systemd-run() { echo "$*"; }; AB_DIR=/x; AB_LOW=1; AAU_AB_PRIO=$1; ab_run true ); }
eq "ab_run idle: slice and SCHED_IDLE" 1 "$(run_prio idle | grep -c -- '--slice=aaubuild.slice.*chrt -i 0 true')"
eq "ab_run low: slice without SCHED_IDLE" "1 0" "$(run_prio low | grep -c -- '--slice=aaubuild.slice.*nice -n 19') $(run_prio low | grep -c chrt)"
eq "ab_run normal: nothing lowered" 0 "$(run_prio normal | grep -cE 'slice|nice|chrt')"
slice_set() { ( systemctl() { echo "$*" >&3; }; AAU_AB_PRIO=$1; ab_prio_apply 3>&1 ); }
eq "slice weight idle" "set-property --runtime aaubuild.slice CPUWeight=idle IOWeight=1" "$(slice_set idle)"
eq "slice weight normal: untouched" "" "$(slice_set normal)"
# the compile ends with 124 after the limit (SECONDS is moved on by the mock): reported as a time limit
timed() { # exit code of the compile, seconds it took
  ( ab_run() { case "$*" in *--noextract*) SECONDS=$((SECONDS + T_SEC)); return "$T_RC" ;; esac; }
    ab_beat() { :; }; ab_kill_all() { :; }; ab_prio_apply() { :; }; cinfo() { :; }
    AB_DIR=/x; STATE_DIR=$(mktemp -d); AAU_AB_MODE=relaxed; AAU_AB_TIMEOUT_H=1; T_RC=$1; T_SEC=$2
    ab_build foo; echo "$? $AB_TIMED_OUT"; rm -rf "$STATE_DIR" )
}
eq "ab_build: stopped by the limit" "1 1" "$(timed 124 3600)"
eq "ab_build: an early 124 is an ordinary failure" "1 0" "$(timed 124 5)"
eq "ab_build: an ordinary failure" "1 0" "$(timed 4 3600)"
eq "ab_build: success" "0 0" "$(timed 0 10)"

# ---- auto-build risk per package: VAUR review, scan, ignore list, installed packages
save_fn has_chaotic_pkgs
has_chaotic_pkgs() { return 1; }
pacman() { [ "$*" = "-Qmq" ] || return 2; printf '%s\n' foo-bin bar baz-git; }
abfresh() { list_match_cache_reset; fresh; setv aur.master yes; setv ab.enable yes; setv ck.scan yes; set_flags; }
lv() { risk_of "$(idx_of "$1")"; printf '%s' "$RISK"; }
abfresh; setv ab.pkgs bar
eq "risk: VAUR build is low" 1 "$(lv ab.pkgs)"
eq "risk: the switch follows a low list" 1 "$(lv ab.enable)"
setv ck.scan no; eq "risk: VAUR build without the scan is low" 1 "$(lv ab.pkgs)"
setv ab.source aur; eq "risk: AUR build without the scan is high" 3 "$(lv ab.pkgs)"
setv ck.scan yes; eq "risk: AUR build with the scan is medium" 2 "$(lv ab.pkgs)"
abfresh; setv ab.pkgs foo-bin; setv ck.ignore '*-bin'; setv ab.source aur
eq "risk: an installed package that is ignored is not scanned" 3 "$(lv ab.pkgs)"
abfresh; setv ab.pkgs baz-git; setv ck.scan no; eq "risk: -git from VAUR with cooldown is medium" 2 "$(lv ab.pkgs)"
setv ab.cooldown 0; eq "risk: -git from VAUR without cooldown is high" 3 "$(lv ab.pkgs)"
eq "risk: cooldown 0 with VAUR is low" 1 "$(lv ab.cooldown)"
setv ab.deps yes; eq "risk: ab.deps with VAUR is low" 1 "$(lv ab.deps)"
abfresh; setv ab.pkgs 'foo-bin bar baz-git'; setv ck.scan no; setv ck.vaur no
eq "risk: ck.scan=no is low when all is built from VAUR" 1 "$(lv ck.scan)"
eq "risk: ck.vaur=no is low when all is built from VAUR" 1 "$(lv ck.vaur)"
setv ab.pkgs 'bar baz-git'
eq "risk: ck.scan=no is medium with a package outside VAUR builds" 2 "$(lv ck.scan)"
eq "risk: ck.vaur=no is medium with a package outside VAUR builds" 2 "$(lv ck.vaur)"
setv ck.vaur yes; eq "risk: ck.scan=no is low with the VAUR check" 1 "$(lv ck.scan)"
abr_summary; eq "risk: auto-build summary" "auto-build: 2 VAUR, 1 -git (upstream not reviewed), 2 without scan" "$ABSUM"
unset -f pacman abfresh lv
restore_fn has_chaotic_pkgs
list_match_cache_reset; reset_catalog; set_flags; TABID=general

# ---- "Packages not to check": entries with ":checks"
eq "skip list: the suffix is kept for ck.ignore only" "a:scan b:vaur,atoll c|c" \
  "$(clean_list 'a:scan b:vaur,atoll c d:scna e: :scan' ck.ignore)|$(clean_list 'a:scan c' au.allow)"
rc_is "skip list: preview matches the name before the colon" 0 list_matches_name foo-git 'foo-*:scan,vaur'
eval "$(sed -n '/^ab_scan_ignored()/,/^}/p' src/engine.sh)"
AAU_CK_IGNORE='a:scan b:vaur c d:atoll,scan'
for c in "a 0" "b 1" "c 0" "d 0"; do rc_is "skip list: auto-build scan of ${c% *}" "${c#* }" ab_scan_ignored "${c% *}"; done
unset AAU_CK_IGNORE
fresh; setv ck.scan yes; setv ck.ignore 'a:vaur b:scan'
rc_is "skip list: a package that skips only VAUR is still scanned" 0 abr_scanned a
rc_is "skip list: a package that skips the scan is not" 1 abr_scanned b
skip_parse 'a b:scan b:vaur c:atoll,vaur,scan foo-*:scan'; skip_value
eq "skip table: entries add up, all three = the bare name" "a b:vaur,scan c foo-*:scan" "$SKV"
skip_cover foo-git; eq "skip table: a pattern covers its column" 4 "$SKC"
skip_cover a; eq "skip table: a plain name is not a pattern" 0 "$SKC"
SK_M[0]=0; skip_value; eq "skip table: nothing checked drops the entry" "b:vaur,scan c foo-*:scan" "$SKV"
skip_parse '*'; skip_value; eq "skip table: a lone star survives" '*' "$SKV"
fresh

# ---- "Packages": one table that edits ab.pkgs and ck.ignore
eval "$(declare -f load_foreign_package_names chaotic_installed_names read_key box_draw render review_state | sed -E 's/^([a-z_]+) \(\)/saved_\1 ()/')"
load_foreign_package_names() { FOREIGN_PACKAGE_QUERY=ok; FOREIGN_PACKAGE_NAMES=(aa bb-git mine); }
chaotic_installed_names() { echo cc; }
read_key() { [ "${#TKEYS[@]}" -gt 0 ] || return 1; KEY=${TKEYS[0]}; TKEYS=("${TKEYS[@]:1}"); }
box_draw() { printf -v TBOX_COLOR '%s\n' "${@:4}"; TBOX=$(sed 's/\x1b\[[0-9;]*m//g' <<<"$TBOX_COLOR"); }
render() { :; }
review_state() { RV=""; }
pk() { # keys... : open the table, send the keys
  local RED=$'\e[31m' BLU=$'\e[34m'
  TKEYS=("$@"); DIRTY=0; COLS=100 ROWS=30 AAU_AUR_SEEN=$TMPD/pkseen AAU_LOCAL_CONF=$TMPD/nolocal tui_pkgs "$(idx_of ab.pkgs)" >/dev/null
}
UP=$'\e[A' DOWN=$'\e[B' RIGHT=$'\e[C'
printf 'local mine\n' > "$TMPD/pkseen"
fresh; setv aur.master yes; setv ck.atoll yes; setv ck.vaur yes; setv ck.scan yes; setv ck.chaotic yes; set_flags
setv ab.pkgs ""; setv ck.ignore ""
pk " " "$RIGHT" " " ""
eq "packages: Space builds, then changes the mode" "aa:strict|" "$(getv ab.pkgs)"
pk "$RIGHT" "$RIGHT" " " ""
eq "packages: Space on a check skips it" "aa:atoll|aa:strict" "$(getv ck.ignore | sed 's/|$//')|$(getv ab.pkgs | sed 's/|$//')"
pk "$DOWN" "$DOWN" a ""
eq "packages: chaotic package, A skips all its checks" "aa:atoll cc|" "$(getv ck.ignore)"
pk "$DOWN" "$DOWN" " " ""
eq "packages: a chaotic package is not built" "aa:strict|" "$(getv ab.pkgs)"
pk + l i b '*' "" ""
eq "packages: + adds a pattern" "aa:atoll cc lib*|" "$(getv ck.ignore)"
pk "$DOWN" "$DOWN" "$DOWN" a ""
eq "packages: a local package without a folder has no check" "aa:atoll cc lib*|" "$(getv ck.ignore)"
case $TBOX in *PACKAGE*FROM*AUTO*AUTO/MANUAL\ CHECK*$'\n'*BUILD*MODE*ATOLL*VAUR*SCAN*NOTE*"PATTERNS AND NOT INSTALLED"*) ok ;; *) bad "packages: the table" "two-line header and pattern rows" "$TBOX" ;; esac
case $TBOX in *"unreviewed source"*|*"set a folder"*) bad "packages: no source or folder notes" "none" "$TBOX" ;; *) ok ;; esac
case $TBOX in *"Name: "*) bad "packages: old colour legend removed" "none" "$TBOX" ;; *) ok ;; esac
case $TBOX_COLOR in
  *$'\e[34maa '*$'\e[31mbb-git '*$'\e[31mmine '*) ok ;;
  *) bad "packages: build risk colours" "AUR blue, -git and local red" "$TBOX_COLOR" ;;
esac
pk " " $'\e'
eq "packages: Esc changes nothing" "0 aa:strict|" "$DIRTY $(getv ab.pkgs)"
# a click: x = box + 3 + name width (14 here) + 12 is the first column of BUILD
setv ab.pkgs ""; setv ck.ignore ""; BOXX=1 BOXY=1
clk() { printf '\e[<0;%s;4M' $((BOXX + 3 + 14 + 12 + $1)); }
pk "$(clk 0)" "$(clk 9)" "$(clk 19)" ""
eq "packages: clicks on BUILD, MODE and the first check" "aa:strict|aa:atoll|" "$(getv ab.pkgs)$(getv ck.ignore)"
unset -f clk
TABID=general; setv ab.enable no; set_flags
rc_is "packages: in General without auto-build" 0 item_shown "$(idx_of ab.pkgs)"
risk_of "$(idx_of ab.pkgs)"; eq "packages: a skipped check is a low risk" 1 "$RISK"
load_foreign_package_names() { FOREIGN_PACKAGE_QUERY=ok; FOREIGN_PACKAGE_NAMES=(aau); }
pk a ""
eq "packages: updater is local and checks do not apply" 'local · · ·' \
  "$(awk '$2 == "aau" { print $3, $(NF-2), $(NF-1), $NF }' <<<"$TBOX")"
eq "packages: no checks can be toggled for aau" 'aa:atoll|' "$(getv ck.ignore)"
for f in load_foreign_package_names chaotic_installed_names read_key box_draw render review_state; do
  unset -f "$f"; eval "$(declare -f "saved_$f" | sed "1s/^saved_//")"; unset -f "saved_$f"
done
unset -f pk
unset -f aur-scan
