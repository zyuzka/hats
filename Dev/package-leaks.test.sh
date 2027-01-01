#!/usr/bin/env bash
# Checks package-leaks.sh on made-up lines, and the addresses inside the program when a
# debug build is there. Run by package-appcast.test.sh, or directly.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
. ./package-leaks.sh

failures=0
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT INT TERM

expectLeaks() {
    local what="$1" want="$2" got
    got=$(findLeaks "$3") || got="<the search failed>"
    if [[ "$want" != "$got" ]]; then
        echo "FAIL ${what}: want [${want}] got [${got}]" >&2
        failures=$((failures + 1))
    fi
}

for leak in 'someone@example.com' '"user"@example.com' 'mail to a@b.co now' 'user@[192.0.2.1]' \
    'user@[IPv6:2001:db8::1]' 'x@xn--e1afmkfd.xn--p1ai' '/Users/someone/projects/x' '/Users/Build User/x' \
    "$HOME/x" 'git@github.com:someone/hats' 'see git@github.com:zyuzka/hats'; do
    expectLeaks "a leak" "$leak" "$leak"
done
for clean in 'hC@9' '-0@9.4@9)' 'plain words' '/Users/' 'git@github.com:zyuzka/hats' \
    'ssh://git@github.com/zyuzka/hats' 'user@10.0.0.1'; do
    expectLeaks "no leak" "" "$clean"
done
expectLeaks "one line under two patterns counts once" "$HOME/a@b.co" "$HOME/a@b.co"
expectLeaks "a leak beside the own strings" "a@b.co" "$(printf 'git@github.com:zyuzka/hats\na@b.co')"

printf 'clean\n' > "$work/clean"
printf 'someone@example.com\n' > "$work/dirty"
refuseLeaks "$work/clean" 2>/dev/null || { echo "FAIL a clean program was refused" >&2; failures=$((failures + 1)); }
if refuseLeaks "$work/dirty" 2>/dev/null; then echo "FAIL a leak was packed" >&2; failures=$((failures + 1)); fi
if refuseLeaks "$work/missing" 2>/dev/null; then echo "FAIL a missing program was packed" >&2; failures=$((failures + 1)); fi
if (LEAK_PATTERN='['; refuseLeaks "$work/clean" 2>/dev/null); then
    echo "FAIL a search that failed was read as no leaks" >&2
    failures=$((failures + 1))
fi

# A debug build holds home paths of its own, so only addresses are looked for in it. It keeps
# the two parts of an own address apart, and the release build joins them.
program="../.build/debug/Hats"
own_parts="git@github.com:
ssh://git@github.com/"
if [[ -f "$program" ]]; then
    addresses=$(strings -a "$program" | grep -E "$LEAK_PATTERN" | grep -vxF "$OWN_STRINGS" | grep -vxF "$own_parts" | sort -u)
    if [[ -n "$addresses" ]]; then
        echo "FAIL the program holds addresses that would stop the release; if they are its own, list them in OWN_STRINGS:" >&2
        echo "$addresses" | cut -c1-200 >&2
        failures=$((failures + 1))
    fi
else
    echo "package-leaks: no debug build, the program itself was not checked"
fi

if (( failures > 0 )); then
    echo "package-leaks: $failures failure(s)" >&2
    exit 1
fi
echo "package-leaks: all checks passed"
