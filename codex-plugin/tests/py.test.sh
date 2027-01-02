#!/usr/bin/env bash
# Matrix for py.sh of the Codex plugin: when it starts python3 -I and when it stays silent.
# The system Python and xcode-select are stood in for through HATS_SYSTEM_PYTHON and HATS_XCODE_SELECT,
# uname through PATH; /usr/bin is not touched. The fake python3 writes down what it was started with.
# The hooks are run as Codex runs them: each command of hooks.json through a shell, with PLUGIN_ROOT set.
#   bash codex-plugin/tests/py.test.sh
set -uo pipefail
plugin_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0; fail=0; failures=""
work=$(mktemp -d "${TMPDIR:-/tmp}/codex-py-test.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM

ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); failures="$failures
  $1: $2"; }
fake() {  # fake <file> <body>
  mkdir -p "$(dirname "$1")"; printf '#!/bin/sh\n%s\n' "$2" >"$1"; chmod +x "$1"
}
python_body='printf "%s\n" "$@" >"$PY_LOG"; cat >"$PY_LOG.stdin"; echo ran; exit "${FAKE_RC:-0}"'
fake "$work/sys/python3" "$python_body"
fake "$work/own/python3" "$python_body"
fake "$work/darwin/uname" 'echo Darwin'
fake "$work/linux/uname" 'echo Linux'
fake "$work/xs-ok" 'echo "$@" >>"$XS_LOG"; echo /Library/Developer/CommandLineTools'
fake "$work/xs-fail" 'echo "$@" >>"$XS_LOG"; echo "xcode-select: error" >&2; exit 2'
mkdir -p "$work/link" "$work/shell"; ln -s "$work/sys/python3" "$work/link/python3"
ln -s /bin/sh "$work/shell/sh"
mkdir -p "$work/cat"; ln -s "$(command -v cat)" "$work/cat/cat"
root="$work/a plugin"; mkdir -p "$root"; cp -R "$plugin_root/scripts" "$plugin_root/hooks" "$root/"

run() {  # run <PATH> <xcode-select> <command line> [VAR=value...]
  local path="$1" xs="$2" line="$3"; shift 3
  rm -f "$work/py.log" "$work/py.log.stdin" "$work/xs.log"
  printf 'input' | env -i PATH="$path" HOME="$work/home" PLUGIN_ROOT="$root" PY_LOG="$work/py.log" XS_LOG="$work/xs.log" \
    HATS_SYSTEM_PYTHON="$work/sys/python3" HATS_XCODE_SELECT="$xs" "$@" /bin/sh -c "$line" >"$work/out" 2>"$work/err"
  rc=$?; out=$(cat "$work/out"); err=$(cat "$work/err")
}
started() {  # started <case> <script>
  if [ $rc -eq 0 ] && [ "$out" = ran ] && [ "$(cat "$work/py.log" 2>/dev/null)" = "$(printf '%s\n' -I "$root/scripts/$2")" ] &&
    [ "$(cat "$work/py.log.stdin")" = input ]; then ok
  else bad "$1" "rc=$rc out=${out:0:200} err=${err:0:200} args=$(cat "$work/py.log" 2>/dev/null)"; fi
}
silent() {  # silent <case>
  if [ $rc -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] && [ ! -e "$work/py.log" ]; then ok
  else bad "$1" "rc=$rc out=${out:0:200} err=${err:0:200} python=$([ -e "$work/py.log" ] && echo started)"; fi
}

# --- every hook of hooks.json
python3 -I -c 'import json, sys
for groups in json.load(open(sys.argv[1], encoding="utf-8"))["hooks"].values():
    for group in groups:
        for hook in group["hooks"]:
            print(hook["command"])' "$root/hooks/hooks.json" >"$work/commands"
if [ "$(wc -l <"$work/commands" | tr -d ' ')" = 4 ]; then ok; else bad "hooks.json holds four hooks" "$(cat "$work/commands")"; fi
while IFS= read -r line; do
  script=${line##*/scripts/}; script=${script%\"}
  run "$work/sys:$work/darwin:/bin" "$work/xs-fail" "$line"
  silent "the placeholder, $script: Python is not started, no output, code 0"
  run "$work/darwin:$work/shell" "$work/xs-fail" "$line"
  silent "no python3, $script: no output, code 0"
  run "$work/sys:$work/darwin:/bin" "$work/xs-ok" "$line"
  started "the Command Line Tools are there, $script: started" "$script"
done <"$work/commands"

# --- the wrapper itself
line='/bin/sh "${PLUGIN_ROOT}/scripts/py.sh" "${PLUGIN_ROOT}/scripts/window.py"'
run "$work/link:$work/darwin:/bin" "$work/xs-fail" "$line"
silent "the placeholder through a link: Python is not started"
if [ "$(cat "$work/xs.log" 2>/dev/null)" = -p ]; then ok; else bad "xcode-select -p is asked once" "$(cat "$work/xs.log" 2>/dev/null)"; fi
run "$work/own:$work/darwin:/bin" "$work/xs-fail" "$line"
started "another python3: started though xcode-select fails" window.py
if [ ! -e "$work/xs.log" ]; then ok; else bad "another python3: xcode-select is not asked" "$(cat "$work/xs.log")"; fi
run "$work/sys:$work/linux:/bin" "$work/xs-fail" "$line"
started "not macOS: started though xcode-select fails" window.py
if [ "$(/usr/bin/uname 2>/dev/null)" = Darwin ]; then
  run "$work/link:/bin" "$work/xs-fail" "$line"
  silent "no uname on PATH: the placeholder is not started either"
fi
run "$work/sys:$work/darwin:$work/cat" "$work/xs-ok" "$line"
started "no sh on PATH: started" window.py
run "$work/sys:$work/darwin:/bin" "$work/xs-ok" "$line" FAKE_RC=3
if [ $rc -eq 3 ]; then ok; else bad "the exit code of Python comes back" "rc=$rc"; fi
run "$work/darwin:/usr/bin:/bin" "$work/xs-fail" "env -u HATS_SYSTEM_PYTHON $line"
silent "without the stand-in the system Python is /usr/bin/python3"

total=$((pass+fail))
if [ $fail -eq 0 ]; then echo "codex py: $pass/$total passed"; exit 0; fi
echo "codex py: $pass/$total passed, $fail failed$failures"; exit 1
