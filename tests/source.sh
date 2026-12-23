# tests/source.sh - sourced by tests/run.sh: where the auto-build gets recipes (ab.source)
save_fn ab_run
ab_run() { printf '%s\n' "$*" >> "$TMPD/source.log"; }
eq "ab.source: VAUR when not set" "VAUR https://vaur.butterfly.so" "$(unset AAU_AB_SOURCE; echo "$(ab_src) $(ab_url)")"
eq "ab.source: aur" "AUR https://aur.archlinux.org" "$(AAU_AB_SOURCE=aur; echo "$(ab_src) $(ab_url)")"
: > "$TMPD/source.log"; AAU_AB_SOURCE=vaur ab_sync pkg >/dev/null 2>&1
eq "ab_sync vaur: VAUR url" 1 "$(grep -c 'git clone .*https://vaur.butterfly.so/pkg.git' "$TMPD/source.log")"
eq "ab_sync vaur: no shallow clone" 0 "$(grep -c -- '--depth' "$TMPD/source.log")"
: > "$TMPD/source.log"; AAU_AB_SOURCE=aur ab_sync pkg >/dev/null 2>&1
eq "ab_sync aur: shallow clone of the AUR" 1 "$(grep -c 'git clone -q --depth 1 -- https://aur.archlinux.org/pkg.git' "$TMPD/source.log")"
restore_fn ab_run
