# shellcheck shell=bash
# library check before an update (au.libs): which libraries disappear, who is reported, what each mode does
save_fn as_user; save_fn have_user
LT=$TMPD/libs; mkdir -p "$LT/db" "$LT/app/sub" "$LT/plain"
: > "$LT/app/libx.so.1"
have_user() { return 0; }
eq "libs: gone libraries" "usr/lib/libproto.so.37.0 usr/lib/libx.so.1" \
  "$(libs_gone $'/usr/lib/libproto.so.37.0\n/usr/lib/libx.so.1\n/usr/lib/libmoved.so.2\n/usr/lib/sub/libp.so\n/usr/bin/x' \
              $'usr/lib/libproto.so.37.1\nusr/lib/libmoved.so.2' | j)"
# mocks: opencv stays, protobuf is updated; "tool" comes from the AUR
scanelf() { case "$*" in *%r*) echo "  -  " ;; *) printf '%s\n' "libproto.so.37.0,libc.so.6 /usr/lib/libcvdnn.so" \
  "libproto.so.37.0 /usr/bin/tool" "libproto.so.37.0 /usr/bin/protoc" "libc.so.6 /usr/bin/other" "libproto.so.37.0 $LT/app/prog" ;; esac; }
fakeroot() { return 0; }
pacman() {
  case "$1" in
    -Sup) echo ":: noise"; echo "extra protobuf" ;;
    -Fl) printf 'protobuf %s\n' usr/lib/libproto.so.37.1 usr/bin/protoc ;;
    -Qq) printf '%s\n' protobuf opencv tool app ;;
    -Qlq) echo /usr/lib/libproto.so.37.0 ;;
    -Qmq) echo tool ;;
    -Qoq) case "$3" in */libcvdnn.so) echo opencv ;; */tool) echo tool ;; */protoc) echo protobuf ;; */prog) echo app ;; esac ;;
  esac
}
as_user() { case "$1" in id) echo 1000 ;; env) echo "protobuf 37.0-1 -> 37.1-1" ;; *) "$@" ;; esac; }
AAU_LIBS_DB=$LT/db AAU_LIBS_DIRS=$LT/plain
: > "$LT/app/libproto.so.37.0"   # "app" ships its own copy beside the program
libs_pending ""; eq "libs: check runs" 0 "$?"
eq "libs: repository package reported" "opencv: libproto.so.37.0" "$(printf '%s' "$LIBS_BAD" | j)"
eq "libs: AUR package only listed for rebuild" "tool" "$LIBS_AUR"
libs_private libx.so.1 "$LT/app/prog"; eq "libs: own copy beside the program" 0 "$?"
libs_private libx.so.1 "$LT/plain/prog"; eq "libs: no own copy" 1 "$?"

lm() { # label AAU_LIBS AAU_AUTO answer want-rc
  local rc; : > "$AAU_STATUS"
  AAU_LIBS=$2 AAU_AUTO=$3 step_libs "" <<<"$4" > "$LT/out" 2>/dev/null; rc=$?
  eq "step_libs $1" "$5" "$rc"
  # such a line would stop every later automatic answer of the service
  eq "step_libs $1: no warning marker" 0 "$(grep -c '^==> WARNING:' "$LT/out")"
}
lm "off" no 0 "" 0
lm "warn goes on" warn 1 "" 0
lm "stop: manual, answered yes" stop 0 y 0
lm "stop: manual, Enter means no" stop 0 "" 1
lm "stop: service never goes on" stop 1 y 1
as_user() { case "$1" in id) echo 1000 ;; env) return 1 ;; *) "$@" ;; esac; }
lm "warn: not checked goes on" warn 1 "" 0
lm "stop: not checked holds the service" stop 1 y 1
unset -f scanelf fakeroot pacman lm
unset AAU_LIBS_DB AAU_LIBS_DIRS
restore_fn as_user; restore_fn have_user
