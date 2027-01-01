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
save_fn ab_rpc_info
ab_rpc_info() { printf 'held\theld\t1-1\talice\n'; }   # the AUR knows "held", not "mylocal"
eq "vaur missing: only what the AUR has, a local package is not reported" held \
  "$(ab_vaur_missing $'good\tgood\t1-1\tbob' good held mylocal)"
ab_rpc_info() { return 1; }
rc_is "vaur missing: AUR not reachable" 1 ab_vaur_missing "" held
restore_fn ab_rpc_info
pill_of() ( GRN=G RED=R_ YEL=Y CYN=C BLU=U B= DIM= R=; eval "$(sed -n '/^pill_v() {/,/^}/p' src/config.sh)"; pill_v "$1"; printf '%s' "$PV" )
eq "ab.source pill: vaur is green" "G‹ vaur   ›" "$(pill_of vaur)"
eq "ab.source pill: aur is red" "R_‹ aur    ›" "$(pill_of aur)"
unset -f pill_of

# manual runs: paru gets the same source
eq "paru source: VAUR" "--aururl https://vaur.butterfly.so --aurrpcurl https://vaur.butterfly.so/rpc" \
  "$(AAU_AB_SOURCE=vaur; paru_src_args; echo "${PARU_SRC[*]}")"
eq "paru source: AUR" "--aururl https://aur.archlinux.org --aurrpcurl https://aur.archlinux.org/rpc" \
  "$(AAU_AB_SOURCE=aur; paru_src_args; echo "${PARU_SRC[*]}")"
printf '[options]\n#AurUrl = https://no.test\nAurUrl = https://vaur.butterfly.so/\n' > "$TMPD/paru.conf"
eq "paru.conf: AurUrl" "https://vaur.butterfly.so" "$(PARU_CONF="$TMPD/paru.conf" paru_conf_url)"

# cached clones of the other source are moved aside, others stay
(
  for c in old:https://aur.archlinux.org/old new:https://vaur.butterfly.so/new own:ssh://aur@aur.archlinux.org/own.git; do
    git init -q "$TMPD/clones/${c%%:*}"; git -C "$TMPD/clones/${c%%:*}" remote add origin "${c#*:}"
  done
  as_user() { "$@"; }
  AURDEST="$TMPD/clones" AAU_AB_SOURCE=vaur paru_fix_clones >/dev/null
)
eq "clones: only the AUR one is moved" "new own" \
  "$(cd "$TMPD/clones" && printf '%s\n' * | grep -v aau-old | LC_ALL=C sort | paste -sd' ' -)"
eq "clones: the old one is kept aside" 1 "$(ls "$TMPD/clones" | grep -c '^old\.aau-old\.')"

# ab.source also steers manual runs: shown while AUR support is on, without auto-build and without the service
src_shown() ( eval "$(sed -n '/^item_shown() {/,/^}/p' src/config.sh)"; K=(ab.source); F_AM=$1; F_SVC=no; F_AURS=no; F_AB=no; item_shown 0 )
rc_is "ab.source: shown without auto-build" 0 src_shown yes
rc_is "ab.source: hidden without AUR support" 1 src_shown no
