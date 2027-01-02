#!/bin/sh
# Runs a hook of this plugin with `python3 -I`, unless no python3 can run here:
#   sh py.sh <script.py>
# On a Mac without the Command Line Tools, /usr/bin/python3 is only a placeholder that opens their
# installer window, and `xcode-select -p` fails. That Python is never started. Then, and when there is
# no python3 at all, the hook says nothing and exits 0. A python3 from anywhere else runs as it is.
# The Claude plugin has the same check in plugin/scripts/py.sh.
# HATS_SYSTEM_PYTHON and HATS_XCODE_SELECT stand in for /usr/bin/python3 and /usr/bin/xcode-select
# in tests, so /usr/bin is never edited.
python=$(command -v python3 2>/dev/null) || exit 0
[ -n "$python" ] || exit 0
if [ "$python" -ef "${HATS_SYSTEM_PYTHON:-/usr/bin/python3}" ] && [ "$(uname 2>/dev/null || /usr/bin/uname 2>/dev/null)" = Darwin ] &&
  ! "${HATS_XCODE_SELECT:-/usr/bin/xcode-select}" -p >/dev/null 2>&1; then
  exit 0
fi
exec "$python" -I "$@"
