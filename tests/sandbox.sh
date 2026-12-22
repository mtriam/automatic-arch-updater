# tests/sandbox.sh - sourced by tests/run.sh: what ab_run asks systemd for (the real thing: sandbox-smoke.sh)
unit() ( # ab_run arguments
  AB_DIR="$TMPD"; AB_USER=aau-build; AAU_AB_NET=0; AB_LOW=0
  systemd-run() { printf '%s\n' "$@"; }
  ab_run "$@"
)
has() { grep -cxF -- "$2" <<<"$1"; }
u=$(unit -n true); v=$(unit true)
eq "sandbox -n: no network" 1 "$(has "$u" PrivateNetwork=yes)"
eq "sandbox with network: no PrivateNetwork" 0 "$(has "$v" PrivateNetwork=yes)"
eq "sandbox with network: localhost and LAN denied" 1 "$(grep -c '^IPAddressDeny=127.0.0.0/8 .*192.168' <<<"$v")"
for p in ProtectHome=yes ProtectSystem=strict NoNewPrivileges=yes CapabilityBoundingSet= --expand-environment=no; do
  eq "sandbox: $p" 1 "$(has "$u" "$p")"
done
eq "mtree: unpacked" ./etc/x "$(printf './etc/x\n' | gzip | sh -c "$AB_MTREE_SH")"
eq "mtree: more than 32 MB gives nothing" 0 "$(head -c 40000000 /dev/zero | gzip | sh -c "$AB_MTREE_SH" | wc -c)"
