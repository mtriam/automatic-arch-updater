# tests/review.sh - sourced by tests/run.sh: what --accept-aur puts on the screen
rv() ( # case answers
  AB_DIR="$TMPD/rv"; AB_STATE="$TMPD/rvstate"; d="$AB_DIR/src/pkg"; rm -rf "$AB_DIR" "$AB_STATE"
  mkdir -p "$d" "$AB_STATE"; rm -f "$TMPD/rv.put"
  g() { git -C "$d" -c user.name=t -c user.email=t@t "$@"; }
  printf 'pkgname=pkg\npkgver=1\n' > "$d/PKGBUILD"; printf 'a\0b' > "$d/blob"; g init -q; g add .; g commit -qm a
  RV_OLD=$(g rev-parse HEAD)
  printf 'pkgname=pkg\npkgver=2\n' > "$d/PKGBUILD"
  case $1 in
    long) seq 500 >> "$d/PKGBUILD" ;;
    binary) printf 'a\0c' > "$d/blob" ;;
    hidden) printf '# x\xe2\x80\xaey\n' >> "$d/PKGBUILD" ;;
  esac
  g add .; g commit -qm b; RV_NEW=$(g rev-parse HEAD)
  case $1 in first) RV_OLD="" ;; same) RV_OLD=$RV_NEW ;; gone) RV_OLD=$(printf '%040d' 9) ;; esac
  ab_run() { "$@"; }; getent() { :; }; pacman() { echo 'pkg 1-1'; }; ab_home_reset() { :; }
  ab_sync() { echo "$RV_NEW"; }; ab_rpc_info() { printf 'pkg\tpkg\t2-1\talice\n'; }
  RV_M=alice; [ "$1" != newmaint ] || RV_M=bob
  ab_rec_get() { [ -z "$RV_OLD" ] || printf 'c:%s\nm:%s\n' "$RV_OLD" "$RV_M"; }
  ab_facts() { printf 'p:blob:%s\n' "$(sha256sum < "$d/blob" | cut -d' ' -f1)"; }
  ab_rec_put() { cat > "$TMPD/rv.put"; }
  if [ "$1" != pipe ]; then
    ab_tty() { true; }; ab_page() { echo "PAGE:${1##*/}"; cat -- "$1"; }
    NO_COLOR=1
  fi
  ab_accept_aur pkg <<<"$2" > "$TMPD/rv.out" 2>&1
)
pages() { grep -o 'PAGE:[a-z]*' "$TMPD/rv.out" | cut -d: -f2 | j; }
saved() { [ -e "$TMPD/rv.put" ] && echo yes || echo no; }
rv plain y; eq "review: complete diff, only the diff" "diff" "$(pages)"; eq "review: accepted" yes "$(saved)"
rv plain $'p\nd\ny'; eq "review: keys p and d" "diff full diff" "$(pages)"; eq "review: accepted after p" yes "$(saved)"
rv plain ""; eq "review: Enter skips" no "$(saved)"
for k in first gone same long binary; do
  rv "$k" ""
  case $k in first) want="full" ;; *) want="diff full" ;; esac
  eq "review: $k shows the whole recipe" "$want" "$(pages)"
done
rv hidden y; eq "review: direction override is written out" 1 "$(grep -c '<U+202E>' "$TMPD/rv.out")"
rv pipe y
eq "review: pipe, diff before the recipe" "=== ---" "$(grep -oE '^(=== |--- pkg/PKGBUILD)' "$TMPD/rv.out" | cut -c1-3 | j)"
eq "review: pipe, no escape codes" 0 "$(grep -c $'\033' "$TMPD/rv.out")"
rv newmaint ""
eq "review: a new maintainer in the diff view and at the question" 2 "$(grep -c '!!! MAINTAINER CHANGED: bob -> alice' "$TMPD/rv.out")"
rv plain ""; eq "review: same maintainer, no warning" 0 "$(grep -c 'MAINTAINER CHANGED' "$TMPD/rv.out")"
maint() ( RV_REC=$1; AB_COLOR=0; ab_rec_get() { printf '%s\n' "$RV_REC"; }; ab_maint_line pkg "$2" )
eq "review: orphaned is named" "!!! MAINTAINER CHANGED: alice -> none (orphaned)" "$(maint m:alice -)"
eq "review: adopted is named" "!!! MAINTAINER CHANGED: none (orphaned) -> eve" "$(maint m:- eve)"
saved_diff() ( # recorded-maintainer
  STATE_DIR="$TMPD/rvsave"; rm -rf "$STATE_DIR"; mkdir -p "$STATE_DIR"; RV_REC=$1
  ab_rec_get() { printf '%s\n' "$RV_REC"; }; ab_show_changes() { :; }
  ab_recipe_diff_save pkg pkg x alice
  cat "$STATE_DIR/ab-pkg.recipediff" 2>/dev/null | j
)
eq "review: key d names a new maintainer" "!!! MAINTAINER CHANGED: bob -> alice" "$(saved_diff m:bob)"
eq "review: no diff and the same maintainer, no file" "" "$(saved_diff m:alice)"
paint() ( # fake bat body
  printf '#!/bin/sh\n%s\n' "$1" > "$TMPD/bat"; chmod +x "$TMPD/bat"
  AB_BAT="$TMPD/bat"; AB_COLOR=1; ab_run() { "$@"; }
  printf 'a=1\nb=2\n' | ab_paint PKGBUILD | od -An -c | tr -d ' \n'
)
plain=$(printf 'a=1\nb=2\n' | od -An -c | tr -d ' \n')
eq "paint: colors are kept" yes "$([ "$(paint 'printf "\033[31m"; cat')" != "$plain" ] && echo yes || echo no)"
eq "paint: changed text is not shown" "$plain" "$(paint 'head -n 1')"
eq "paint: a failing bat gives plain text" "$plain" "$(paint 'exit 1')"
