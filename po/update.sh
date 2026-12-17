#!/usr/bin/env bash
# Refresh the tray translation template after changing translatable strings.
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in xgettext msgmerge; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "po/update.sh: $tool is missing (install gettext)" >&2
    exit 1
  }
done
xgettext --language=Python --from-code=UTF-8 --keyword=_ --keyword=N_ --no-wrap --sort-by-file \
  --package-name=aau \
  --msgid-bugs-address=https://github.com/mtriam/automatic-arch-updater/issues \
  -o po/aau.pot src/aau-tray
for po in po/*.po; do
  [ -f "$po" ] || continue
  msgmerge --update --backup=none --no-wrap --quiet "$po" po/aau.pot
done
echo "po/aau.pot and the po files are up to date"
