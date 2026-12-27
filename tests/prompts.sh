# shellcheck shell=bash
# what counts as a question for the expect part, and who reads the sync database of the user in libs_hint
pt_src=$(awk '/EXPECT_SCRIPT <<.EOF./ { f = 1; next } f && $0 == "EOF" { exit } f' src/engine.sh)
pt_dir=$(mktemp -d)
printf 'yes\tyn\t(?:Proceed with installation\\?)\\s*\\[[A-Za-z]/[A-Za-z]\\]\\s*$\n' > "$pt_dir/rules"
pt_run() { # AAU_AUTO, what to type at "): " ("" = nothing); the program is the script on stdin
  { echo '#!/usr/bin/env bash'; cat; } > "$pt_dir/prog"
  chmod +x "$pt_dir/prog"
  : > "$pt_dir/status"
  local src=$pt_src
  # the service case waits for the timeout; a manual run keeps it, or the timeout itself would hand over the keyboard
  [ "$1" != 1 ] || src=${src/set timeout 90/set timeout 2}
  S=$src TYPE=$2 AAU_BIN="$pt_dir/prog" AAU_LOG="$pt_dir/log" AAU_RULES="$pt_dir/rules" AAU_SQUEEZE=0 AAU_AUTO=$1 \
  AAU_AUTO_IDLE=60 AAU_NEWS_LAST="$pt_dir/news" AAU_SUMMARY=0 AAU_STATE_DIR="$pt_dir" AAU_STATUS="$pt_dir/status" \
  AAU_TRACE="$pt_dir/trace" expect -c 'set timeout 20
    spawn -noecho sh -c {expect -c "$S"; echo "rc=$?"}
    if {$env(TYPE) ne ""} {
      expect -timeout 8 {\): } {} timeout { puts "NOT SHOWN"; exit 1 }
      after 500
      send -- "$env(TYPE)\r"
    }
    expect eof
    wait' 2>&1
}
pt_has() { # name, text that must be there, output
  case $3 in *"$2"*) ok ;; *) bad "$1" "$2" "$3" ;; esac
}

pt_out=$(pt_run 1 "" <<'P'
echo "==> module status [n/a], nothing to do"
echo done
P
)
pt_has "expect: [x/y] inside a line is no question" "rc=0" "$pt_out"

pt_out=$(pt_run 1 "" <<'P'
printf ':: Proceed with installation? [Y/n] '
read -r -t 10 a
echo "answered [$a]"
P
)
pt_has "expect: a known question is answered" "answered [y]" "$pt_out"

pt_out=$(pt_run 1 "" <<'P'
printf ':: Proceed with installation? [Y/n]\033[0m \033[?25h'
read -r -t 10 a
echo "answered [$a]"
P
)
pt_has "expect: pacman switches the cursor on after the question" "answered [y]" "$pt_out"

pt_out=$(pt_run 1 "" <<'P'
echo ':: Proceed with installation? [Y/n] '
printf ':: Remove everything? [y/N] '
read -r -t 10 a
echo "second [$a]"
P
)
pt_has "expect: nothing is typed ahead into the next question" "rc=3" "$pt_out"
case $pt_out in *'second [y]'*) bad "expect: no answer to a finished line" "no answer" "$pt_out" ;; *) ok ;; esac

pt_out=$(pt_run 0 "1 2" <<'P'
printf 'Enter a selection (default=all): '
read -r -t 15 a
echo "got [$a]"
P
)
pt_has "expect: manual run, a question ending in '): ' is yours at once" "got [1 2]" "$pt_out"

pt_out=$(pt_run 1 "" <<'P'
printf 'Enter a selection (default=all): '
read -r -t 15 a
P
)
pt_has "expect: service, a question ending in '): ' stops the run" "waiting for something aau does not know" "$pt_out"
rm -rf -- "$pt_dir"

# libs_hint: a database directory of the user is read through as_user, the system one directly
pt_mark=$(mktemp)
save_fn as_user
as_user() { echo used >> "$pt_mark"; "$@"; }
pacman() { case $1 in -Si) printf 'Repository      : extra\nVersion         : 2-1\n' ;; -Q) echo "$3 1-1" ;; esac; }
vercmp() { echo 1; }
pt_out=$(libs_hint foo /some/db)
pt_has "libs_hint: repository from the user's database" "extra/foo" "$pt_out"
eq "libs_hint: the user's database is read as the user" used "$(cat "$pt_mark")"
: > "$pt_mark"
libs_hint foo "" >/dev/null
eq "libs_hint: the system database needs no as_user" "" "$(cat "$pt_mark")"
unset -f pacman vercmp
restore_fn as_user
rm -f -- "$pt_mark"
