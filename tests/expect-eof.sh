# shellcheck shell=bash
# the program ends while the keyboard is with you (password, question): no "spawn id not open", exit code kept
ee_src=$(awk '/EXPECT_SCRIPT <<.EOF./ { f = 1; next } f && $0 == "EOF" { exit } f' src/engine.sh)
ee_dir=$(mktemp -d); : > "$ee_dir/rules"
ee_run() { # prompt, exit code of the program
  printf '#!/bin/sh\nprintf "%%s" "%s"\nstty raw -echo\ndd bs=1 count=1 >/dev/null 2>&1\nexit %s\n' "$1" "$2" > "$ee_dir/prog"
  chmod +x "$ee_dir/prog"
  S=$ee_src AAU_BIN="$ee_dir/prog" AAU_LOG="$ee_dir/log" AAU_RULES="$ee_dir/rules" AAU_SQUEEZE=0 AAU_AUTO=0 \
  AAU_AUTO_IDLE=60 AAU_NEWS_LAST="$ee_dir/news" AAU_SUMMARY=0 AAU_STATE_DIR="$ee_dir" AAU_STATUS="$ee_dir/status" \
  AAU_TRACE="$ee_dir/trace" expect -c 'set timeout 10
    spawn -noecho sh -c {expect -c "$S"; echo "rc=$?"}
    expect -re {: |\] }
    after 500
    send "y"
    expect eof
    wait' 2>&1
}
for ee_p in '[sudo] password for t: ' 'Proceed? [Y/n] '; do
  for ee_rc in 0 1; do
    ee_out=$(ee_run "$ee_p" "$ee_rc")
    case $ee_out in
      *"spawn id"*) bad "expect: end during input ($ee_p)" "no expect error" "$ee_out" ;;
      *"rc=$ee_rc"*) ok ;;
      *) bad "expect: exit code kept ($ee_p)" "rc=$ee_rc" "$ee_out" ;;
    esac
  done
done
rm -rf -- "$ee_dir"
