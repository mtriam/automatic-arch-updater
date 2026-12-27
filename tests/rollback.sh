# shellcheck shell=bash
# aau --rollback when a step fails or is declined: what went back can still be held
rb_dir=$(mktemp -d)
rb_src=$(awk '/^(rollback_package_state|aau_rollback)\(\) \{/ { f = 1 } f { print } f && /^}/ { f = 0 }' src/client.sh)
rb_src=${rb_src//\/var\/log\/pacman.log/$rb_dir/pacman.log}
rb_src=${rb_src//\/run\/aau.lock/$rb_dir/no-lock}
rb_src=${rb_src//\/usr\/bin\/aau-logs/$rb_dir/no-aau-logs}
: > "$rb_dir/pacman.log"
# $1 = the pacman operation that fails ("" = none). The transaction: foo upgraded 1-1 -> 2-1, bar installed.
rb_run() (
  eval "$rb_src"
  fail=$1; foo=2-1; : > "$rb_dir/held"; : > "$rb_dir/asked"
  rollback_tx() { printf 'T\nupgraded\tfoo\t1-1\t2-1\ninstalled\tbar\t3-1\t\n'; }
  pacman-conf() { :; }
  pacman() { case $3 in foo) echo "foo $foo" ;; bar) echo "bar 3-1" ;; esac; }
  rollback_package_source() { echo /cache/foo-1-1-any.pkg.tar.zst; }
  setup_colors() { YEL="" R="" DIM="" GRN="" RED=""; }
  ask_yn() { echo "$1" >> "$rb_dir/asked"; }
  pm_run() { [ "$2" != "$fail" ] || return 1; [ "$2" != -U ] || foo=1-1; }
  held_add() { printf '%s\n' "$@" > "$rb_dir/held"; }
  aau_rollback 2>&1
  echo "rc=$?"
)
rb_has() { case $3 in *"$2"*) ok ;; *) bad "$1" "$2" "$3" ;; esac; }

rb_out=$(rb_run "")
rb_has "rollback: success" "rc=0" "$rb_out"
eq "rollback: success offers the hold" "foo 2-1" "$(cat "$rb_dir/held")"

rb_out=$(rb_run -R)
rb_has "rollback: a failed removal is an error" "rc=1" "$rb_out"
rb_has "rollback: the step left to do is named" "sudo pacman -R -- bar" "$rb_out"
eq "rollback: a failed removal still offers the hold" "foo 2-1" "$(cat "$rb_dir/held")"

rb_out=$(rb_run -U)
rb_has "rollback: nothing restored is an error" "rc=1" "$rb_out"
eq "rollback: nothing restored, nothing held" "" "$(cat "$rb_dir/held")"
eq "rollback: nothing restored, only the first question" 1 "$(wc -l < "$rb_dir/asked" | tr -d ' ')"
rm -rf -- "$rb_dir"
