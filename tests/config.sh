# tests/config.sh - sourced by tests/run.sh: config_text -> file -> load_config round trip

conf_trusted() { return 0; }   # the real check wants a root-owned file; this test writes into a temp dir
CONF="$TMPD/etc/aau.conf"; mkdir -p "$TMPD/etc"

reset_catalog() { K=(); S=(); L=(); D=(); T=(); DOM=(); IDS=(); TI=(); DE=(); V=(); VS=(); HAVE=(); load_catalog; }
snap() { local i out=""; for ((i = 0; i < ${#K[@]}; i++)); do out+="${K[i]}=${V[i]}|${VS[i]}"$'\n'; done; printf '%s' "$out"; }
setv() { local i; i=$(idx_of "$1"); V[i]=$2; [ $# -lt 3 ] || VS[i]=$3; }
getv() { local i; i=$(idx_of "$1"); printf '%s|%s' "${V[i]}" "${VS[i]}"; }

reset_catalog
eq "config: mouse-wheel navigation defaults on" "yes|" "$(getv opt.mouse)"
eq "config: one logs window defaults on" "yes|" "$(getv opt.onelogs)"
eq "config: one config window defaults on" "yes|" "$(getv opt.oneconf)"
setv au.news ask skip; setv pm.install ask yes; setv au.reboot ask yes; setv au.pacnew ask notify; setv au.orphans ask notify
setv au.services smart stop; setv hm.none ask stop; setv pr.noreview yes; setv opt.hm yes; setv aur.master yes
setv opt.mouse no; setv ab.source aur; setv ab.ac yes
setv ck.ignore "foo-git lib32-*"; setv ab.pkgs "bar:strict baz"; setv ab.cooldown 7; setv svc.every 30m
setv au.keep "foo.service bar-*"; setv au.allow "foo.service bar@*"; setv au.keepn 7; setv au.dl no stop
setv desk.aau no; setv desk.config yes; setv desk.logs no; setv desk.tray yes
setv nt.level alert; setv nt.success no; setv nt.warnmax 8; setv nt.stale 0; setv nt.repeat 6h
before=$(snap)
config_text > "$CONF"
reset_catalog; load_config
eq "config round trip: every value and every service value survives" "$before" "$(snap)"
if grep -qx "# aau-config-version: $CONFIG_VERSION" "$CONF"; then ok; else bad "config: version header" "# aau-config-version: $CONFIG_VERSION" "missing"; fi
eq "config: version read back" "$CONFIG_VERSION" "$CONF_VERSION"
eq "config: nothing is new in a freshly written file" 0 "${#CONF_NEW[@]}"

# version 6: pr.review + pr.accept -> pr.noreview
for pair in "yy ask yes" "yy no yes" "yes ask no" "yes yes no" "yes no no" "no no no"; do
  read -r old acc want <<<"$pair"
  printf '# aau-config-version: 5\n%s\tpr.review\n%s\tpr.accept\n' "$old" "$acc" > "$CONF"
  reset_catalog; load_config
  eq "config v6: review=$old accept=$acc" "$want|" "$(getv pr.noreview)"
  eq "config v6: old keys are not unknown ($old $acc)" "" "${CONF_UNKNOWN[*]}"
done
printf '# aau-config-version: 6\nyy\tpr.review\n' > "$CONF"; reset_catalog; load_config
eq "config v6: a version 6 file is not migrated again" "no|" "$(getv pr.noreview)"
config_text > "$CONF"

# a key that the file does not mention (an option added after the file was written)
awk -F'\t' '/^#/ || $NF != "au.cache"' "$CONF" > "$CONF.2" && mv -f "$CONF.2" "$CONF"
reset_catalog; load_config
eq "config: a missing key is reported as new" "au.cache" "${CONF_NEW[*]}"
eq "config: a missing key keeps its default" "yes|" "$(getv au.cache)"

# invalid values and unsafe text never get in (later lines win, so they replace the valid ones above)
printf '%s\t%s\n' bogus pm.install bogus pm.install@service 9x ab.cooldown 1h30m svc.every 'a$(x) bogus:x' ab.pkgs 'a$(x) b' ck.ignore >> "$CONF"
reset_catalog; load_config
eq "config: invalid yes/no value -> default" "yes|" "$(getv pm.install)"
eq "config: invalid ab.pkgs entry is dropped" "|" "$(getv ab.pkgs)"
eq "config: invalid cooldown -> default" "3|" "$(getv ab.cooldown)"
eq "config: invalid interval -> default" "1h|" "$(getv svc.every)"
eq "config: unsafe list entries are dropped" "b|" "$(getv ck.ignore)"

# a config written before "Remove stale download directories" existed: au.dl follows au.cache
awk -F'\t' '/^#/ || ($NF != "au.dl" && $NF != "au.dl@service")' "$CONF" > "$CONF.2" && mv -f "$CONF.2" "$CONF"
printf 'no\tau.cache\n' >> "$CONF"
reset_catalog; load_config
eq "config: au.dl inherits au.cache from an older file" "no|" "$(getv au.dl)"
printf '0\tau.keepn\n' >> "$CONF"
reset_catalog; load_config
eq "config: an invalid number of versions -> default" "3|" "$(getv au.keepn)"
printf '0\tnt.warnmax\n100000\tnt.stale\n5s\tnt.repeat\n' >> "$CONF"
reset_catalog; load_config
eq "config: invalid notification warning limit -> default" "4|" "$(getv nt.warnmax)"
eq "config: invalid stale limit -> default" "3d|" "$(getv nt.stale)"
printf '48\tnt.stale\n' >> "$CONF"
reset_catalog; load_config
eq "config: an old stale value in hours is converted" "2d|" "$(getv nt.stale)"
eq "config: invalid repeat interval -> default" "1d|" "$(getv nt.repeat)"

# a cooldown with a leading zero is a decimal number (08 used to be an arithmetic error, 010 meant 8 days)
printf '08\tab.cooldown\n' >> "$CONF"
reset_catalog; load_config
eq "config: cooldown 08 is 8 days" "8|" "$(getv ab.cooldown)"
printf '010\tab.cooldown\n' >> "$CONF"
reset_catalog; load_config
eq "config: cooldown 010 is 10 days" "10|" "$(getv ab.cooldown)"
eq "apply_opts: the cooldown reaches the engine as a decimal number" "10" "$( i=$(idx_of ab.cooldown); V[i]=010; apply_opts; echo "$AAU_AB_DAYS" )"

# the default of "Never restart these" had ".service" in every name: that exact old list becomes the new default
printf '%s\tau.keep\n' "$(services_keep_old_default)" >> "$CONF"
reset_catalog; load_config
eq "config: the old default list (with .service) is migrated" "$SERVICES_KEEP_DEFAULT|" "$(getv au.keep)"
case "$SERVICES_KEEP_DEFAULT" in *.service*) bad "default protected list has no .service" "none" "$SERVICES_KEEP_DEFAULT" ;; *) ok ;; esac
printf 'foo.service bar-*\tau.keep\n' >> "$CONF"
reset_catalog; load_config
eq "config: a list of your own is left as it is" "foo.service bar-*|" "$(getv au.keep)"
# an empty value after the tab is a value (it clears a list), not a missing one
printf '\t%s\n' ck.ignore >> "$CONF"
reset_catalog; load_config
eq "config: an empty value clears a text list" "|" "$(getv ck.ignore)"
printf '\t%s\n' au.keep >> "$CONF"
reset_catalog; load_config
eq "config: an empty protected-services list is ignored (it cannot be empty)" "$SERVICES_KEEP_DEFAULT|" "$(getv au.keep)"
printf '\t%s\n' au.allow >> "$CONF"
reset_catalog; load_config
eq "config: the exceptions list can be cleared" "|" "$(getv au.allow)"
printf '# aau-config-version: 4\nfoo\tau.allow\n' > "$CONF"
reset_catalog; load_config
eq "config v4: deny-first drops the inactive exceptions" "|" "$(getv au.allow)"
printf '# aau-config-version: 4\nfoo\tau.allow\nallow-first\tau.restart-order\n' > "$CONF"
reset_catalog; load_config
eq "config v4: allow-first keeps the exceptions" "foo|" "$(getv au.allow)"
eq "config: the removed key is not reported as unknown" 0 "${#CONF_UNKNOWN[@]}"

# ---- config version 4: pacnew "no" used to remind, so it becomes notify; orphans "stop" becomes notify, "no" stays
printf '# aau-config-version: 3\nno\tau.pacnew@service\nstop\tau.orphans@service\n' > "$CONF"
reset_catalog; load_config
eq "config v3: pacnew no (it reminded) -> notify" "ask|notify" "$(getv au.pacnew)"
eq "config v3: orphans stop -> notify" "ask|notify" "$(getv au.orphans)"
printf '# aau-config-version: 3\nno\tau.orphans@service\n' > "$CONF"
reset_catalog; load_config
eq "config v3: orphans no stays no (silent)" "ask|no" "$(getv au.orphans)"
printf '# aau-config-version: 4\nno\tau.pacnew@service\n' > "$CONF"
reset_catalog; load_config
eq "config v4: pacnew no stays no (silent)" "ask|no" "$(getv au.pacnew)"

# ---- the manual "yes" for pacnew is gone: an old file that has it gets the default, ask
printf '# aau-config-version: %s\nyes\tau.pacnew\n' "$CONFIG_VERSION" > "$CONF"
reset_catalog; load_config
eq "config: an old pacnew yes becomes ask" "ask" "$(v=$(getv au.pacnew); echo "${v%|*}")"

# ---- a config made without the menu (aau --install, aau-config --defaults) gets the recommended service values
reset_catalog; fill_service_defaults
eq "fill_service_defaults: orphans -> notify (the service never stops on them)" "ask|notify" "$(getv au.orphans)"
eq "fill_service_defaults: pacnew -> notify (the service cannot merge files)" "ask|notify" "$(getv au.pacnew)"
eq "fill_service_defaults: pm.install -> yes" "yes|yes" "$(getv pm.install)"
eq "fill_service_defaults: reboot -> warn" "no|warn" "$(getv au.reboot)"
eq "fill_service_defaults: a key without a service value is untouched" "yes|" "$(getv au.update)"
reset_catalog; setv pm.install ask stop; setv au.pacnew ask no; fill_service_defaults
eq "fill_service_defaults: an explicit service value stays" "ask|stop" "$(getv pm.install)"
eq "fill_service_defaults: an explicit service value stays (no)" "ask|no" "$(getv au.pacnew)"
reset_catalog

# ---- a file without a version line was written by hand: no migration of old files applies to it
printf 'foo\tau.allow\nno\tau.pacnew@service\n' > "$CONF"; reset_catalog; load_config
eq "config without version: the exceptions stay" "foo|" "$(getv au.allow)"
i=$(idx_of au.pacnew); eq "config without version: a service \"no\" stays no" no "${VS[i]}"
# ---- invalid values are reported
printf '# aau-config-version: %s\nNo\tau.cache\nnope\tau.pacnew@service\n' "$CONFIG_VERSION" > "$CONF"; reset_catalog; load_config
eq "config: invalid values are named" "au.cache=No au.pacnew@service=nope" \
  "$(tr ',' '\n' <<<"$CONF_INVALID" | sed 's/^ //' | sort | paste -sd' ' -)"

# ---- values of text options that are not used are reported too
printf '# aau-config-version: %s\n' "$CONFIG_VERSION" > "$CONF"
printf '%s\t%s\n' 14d ab.cooldown 2:00-6:00 up.hours '30%' up.minbat '6 h' nt.repeat 'foo a$(x)' au.allow '' au.keep >> "$CONF"
reset_catalog; load_config
eq "config: invalid text values are named" "ab.cooldown au.allow au.keep nt.repeat up.hours up.minbat" \
  "$(grep -oE '[a-z]+\.[a-z]+=' <<<"$CONF_INVALID" | tr -d = | sort | paste -sd' ' -)"
printf '# aau-config-version: %s\n' "$CONFIG_VERSION" > "$CONF"
printf '%s\t%s\n' 010 ab.cooldown 48 nt.stale '  foo.service   bar@* ' au.allow '' ab.pkgs 'a$(x) b' ck.ignore >> "$CONF"
reset_catalog; load_config
eq "config: accepted spellings are not reported" "" "$CONF_INVALID"
printf '# aau-config-version: %s\n%s\tau.keep\n' "$CONFIG_VERSION" "$(services_keep_old_default)" > "$CONF"
reset_catalog; load_config
eq "config: the migrated old default of au.keep is not reported" "" "$CONF_INVALID"

# ---- a file that cannot be read is an error, not a file full of defaults (the tests never run as root)
chmod 000 "$CONF"
rc_is "config: an unreadable file stops the load" 1 eval '(load_config)'
chmod 644 "$CONF"
