# tests/gaps.sh - sourced by tests/run.sh: sources without checksum, root AUR check, unit template
gap_facts() ( # srcinfo
  mock_src=$1
  ab_run() { case "$*" in *printsrcinfo*) printf '%s\n' "$mock_src" ;; esac; }
  AB_DIR="$TMPD/gap"
  ab_facts pkg | grep '^s:' | j
)
eq "facts: unsigned signature file" "s:foo-%V.tar.gz.sig" "$(gap_facts $'pkgver = 1.2.3\nsource = https://x.org/foo-1.2.3.tar.gz\nsource = https://x.org/foo-1.2.3.tar.gz.sig\nsha256sums = abc\nsha256sums = SKIP')"
eq "facts: a VCS source is not listed" "" "$(gap_facts $'source = git+https://x.org/foo.git\nsha256sums = SKIP')"
eq "facts: one real checksum is enough" "" "$(gap_facts $'source = https://x.org/a.tar.gz\nsha256sums = SKIP\nb2sums = abc')"
eq "facts: per-architecture source" "s:bar" "$(gap_facts $'source_x86_64 = bar::https://x.org/y\nsha256sums_x86_64 = SKIP')"

AB_STATE="$TMPD/gap-state"; mkdir -p "$AB_STATE"
printf 'c:abc\nm:alice\ns:foo.sig\nv:3\n' > "$AB_STATE/v3"
printf 'c:abc\nm:alice\ns:SKIP\nv:2\n' > "$AB_STATE/v2"
rc_is "gate: known source without checksum" 0 ab_gate v3 alice 's:foo.sig'
eq "gate: another source without checksum" "source without checksum (SKIP) appeared: evil.sh" "$(ab_gate v3 alice $'s:evil.sh\ns:foo.sig')"
rc_is "gate: a v:2 baseline with SKIP accepts the new format" 0 ab_gate v2 alice $'s:foo.sig\nv:3'
AB_STATE="$TMPD/state"

eq "root AUR check has no controlling terminal" 1 "$(grep -c -- '-- setsid -w env -i ' src/aurck.sh)"
eq "both units carry the template version" 2 "$(grep -cx 'X-AAU-Template=$UNIT_TEMPLATE' src/client.sh)"
eq "aau-run.service keeps CAP_NET_ADMIN (ab_run brings up lo in the build netns)" 0 "$(grep -c '^CapabilityBoundingSet=.*CAP_NET_ADMIN' src/client.sh)"

# held_back follows ATOLL_CHAOTIC_REPO
pacman() { printf 'Repository      : my-repo\n'; }
AAU_HOLD=foo
eq "held_back: custom chaotic repo" "foo" "$(ATOLL_CHAOTIC_REPO=my-repo held_back 'foo 1 -> 2')"
eq "held_back: other repo without the override" "" "$(held_back 'foo 1 -> 2')"
AAU_HOLD=''
unset -f pacman

# the tray shows what the service is building: a marker with the pkgbase, removed when the build ends
eq "building marker: holds the package base" "foo-git" "$( STATE_DIR="$TMPD/bld"; mkdir -p "$STATE_DIR"; ab_building_set foo-git; cat "$STATE_DIR/building" )"
eq "building marker: removed at the end" no "$( STATE_DIR="$TMPD/bld"; ab_building_clear; [ -e "$STATE_DIR/building" ] && echo yes || echo no )"
eq "building marker: no state dir is no error" 0 "$( STATE_DIR="$TMPD/none"; ab_building_set foo-git; echo $? )"

