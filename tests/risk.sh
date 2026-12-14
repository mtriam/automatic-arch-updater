# tests/risk.sh - sourced by tests/run.sh after tests/config.sh: risk levels, what the menu shows, warnings, CLI checks
# shellcheck disable=SC1091
source src/config.sh
NO_COLOR=1 setup_colors
HAS_CHAOTIC=0
fresh() { reset_catalog; set_flags; RONLY=0; HAS_CHAOTIC=0; TABID=general; }
warn_has() { item_warn "$(idx_of "$2")"; case "$IW" in *"$3"*) ok ;; *) bad "item_warn: $1" "contains [$3]" "$IW" ;; esac; }

# ---- a default config has nothing of high risk
reset_catalog; init_svc_item; setv svc.enable yes; set_flags; RONLY=0; HAS_CHAOTIC=0
risk_totals
eq "risk: a default config has no high-risk option" 0 "${RT[3]}"

# ---- the package checks are a risk only where there is something to check
fresh; i=$(idx_of ck.chaotic)
HAS_CHAOTIC=1; risk_of "$i"; eq "risk: ck.chaotic=no is high when chaotic-aur is configured" 3 "$RISK"
HAS_CHAOTIC=0; risk_of "$i"; eq "risk: ck.chaotic=no is harmless without chaotic-aur" 0 "$RISK"
i=$(idx_of ck.scan); risk_of "$i"; eq "risk: ck.scan=no is harmless while AUR is off" 0 "$RISK"
setv aur.master yes; set_flags; risk_of "$i"; eq "risk: ck.scan=no is high once AUR is on" 3 "$RISK"
i=$(idx_of ck.atoll); risk_of "$i"; eq "risk: ck.atoll=no is medium once AUR is on" 2 "$RISK"

# ---- what the menu shows
fresh
rc_is "menu: AUR items are hidden while AUR support is off" 1 item_shown "$(idx_of pr.review)"
setv aur.master yes; set_flags
rc_is "menu: AUR items are shown once AUR support is on" 0 item_shown "$(idx_of pr.review)"
rc_is "menu: auto-build lists are hidden while auto-build is off" 1 item_shown "$(idx_of ab.allow)"
setv ab.enable yes; set_flags
rc_is "menu: auto-build lists are shown with auto-build on" 0 item_shown "$(idx_of ab.allow)"
rc_is "menu: notification master switch is shown for service" 0 item_shown "$(idx_of nt.enable)"
rc_is "menu: notification settings are shown by default" 0 item_shown "$(idx_of nt.level)"
setv nt.enable no; set_flags
rc_is "menu: notification details hide while notifications are off" 1 item_shown "$(idx_of nt.level)"
setv nt.enable yes; set_flags
i=$(idx_of nt.enable); risk_of "$i" no; eq "risk: silencing all service notifications is medium" 2 "$RISK"
setv au.reboot no warn; setv nt.reboot no; set_flags
item_warn "$(idx_of nt.reboot)"
case "$IW" in *"reboot-needed notices are hidden"*) ok ;; *) bad "item_warn: hidden reboot notification" "warns" "$IW" ;; esac
fresh; init_svc_item; setv nt.needs no; set_flags
item_warn "$(idx_of nt.needs)"
case "$IW" in *"stops the service"*) ok ;; *) bad "item_warn: hidden needs-you notification" "warns" "$IW" ;; esac
fresh; setv au.cache no; set_flags
rc_is "menu: versions to keep are always shown (General)" 0 item_shown "$(idx_of au.keepn)"
tab_count() { local t r n=0; for t in general service manual advanced; do TABID=$t; build_rows; for r in "${ITEMROWS[@]}"; do [ "${RREF[r]}" = "$1" ] && n=$((n + 1)); done; done; echo "$n"; }
eq "menu: versions to keep are on exactly one tab" 1 "$(tab_count "$(idx_of au.keepn)")"
eq "menu: ... and it is General" "general" "$(TABID=general; build_rows; for r in "${ITEMROWS[@]}"; do [ "${RREF[r]}" = "$(idx_of au.keepn)" ] && echo general; done)"
fresh; setv au.services smart; set_flags
eq "menu: protected services are on exactly one tab" 1 "$(tab_count "$(idx_of au.keep)")"

# ---- options that follow other options
fresh; setv au.orphans yes; sync_orphans "ask|"
eq "sync_orphans: orphans=yes forces pm.remove=yes" "yes|" "$(getv pm.remove)"
fresh; setv pr.review yy; sync_accept yes
eq "sync_accept: review=yy accepts the changes" "yes|" "$(getv pr.accept)"

# ---- conflicts and missing programs
fresh; item_warn "$(idx_of ck.scan)"
eq "item_warn: nothing to say on a default config" "" "$IW"
fresh; setv aur.master yes; setv ab.enable yes; set_flags
warn_has "empty allowlists" ab.enable "allowlists are empty"
setv ab.allow "foo-git"; warn_has "-git on the normal allowlist" ab.allow "is a -git package"
setv ab.allow ""; setv ab.vcs "foo"; warn_has "non -git on the VCS list" ab.vcs "is not a -git package"
setv ab.vcs "foo-*"; item_warn "$(idx_of ab.vcs)"
case "$IW" in *"not a -git"*) bad "item_warn: globs are not judged" "no list warning" "$IW" ;; *) ok ;; esac
fresh; setv aur.master yes; setv ab.enable yes; setv ab.allow foo; VS[$(idx_of aur.enable)]=no; set_flags
warn_has "auto-build with AUR off in the service" aur.enable "AUR is off in the service"
fresh; setv aur.master yes; set_flags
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
rc_is "cli_valid: unsafe list" 1 cli_valid "$(idx_of ab.allow)" 0 'a;b'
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
