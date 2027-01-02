# The check that no home path and no e-mail address is inside the program Dev/package.sh packs.
# Sourced by package.sh, and by Dev/package-leaks.test.sh.

# Nothing user-specific lives in the bundle — credentials are in the keychain and
# the account list in ~/Library/Application Support/Hats — but check rather than assert, because a
# leak here would ship someone's tokens to their friends.
# The pattern has to be an actual address shape. A bare `@` matches machine code
# constantly — the first version of this check found 83 "leaks", every one of them
# a byte sequence like `hC@9`, and refused to package a clean bundle.
# What leaks is the home PATH, not the bare username, and searching for the name
# was the bug: spliced unanchored into the alternation it matched one letter, so on
# an account called `u` or `max` most of the binary matched and packaging refused
# every clean bundle. Making it a fixed string does not help — a one-letter needle
# matches as a substring either way. An embedded absolute home path is how a build
# actually carries an account.
#
# The pattern is written for ANY account rather than this one. `$HOME/` only finds
# what the packaging machine happens to be called, so a bundle built elsewhere — a
# colleague's machine, CI, a container — carries their path straight through the
# check. `/Users/<name>/` is anchored on both sides, so it keeps the property the
# bare username lost. Measured on the real release binary: 0 hits for each pattern.
# The home component excludes only `/`. Excluding whitespace as well looked tidier
# and was a hole: a macOS home directory may carry a space, and `/Users/Build User/`
# is the standard one on a shared build machine, so a bundle built there walked past
# the check. Measured: `/Users/Build User/x` gives 0 hits against the pattern that
# excluded whitespace and 1 against the one that does not. The direction is the one
# stated below — a matcher that is too broad refuses a package and is visible, one
# that is too narrow ships the path.
# The address pattern names what the part before the @ CANNOT contain instead of enumerating
# what it may: two rounds of enumerating missed `"user name"@example.com` and its like.
# After the @ it wants a dotted name that ends in two letters or more, as every top-level
# domain does, or a bracketed literal such as `user@[192.0.2.1]`. Without the two letters
# random bytes of a real build matched: `-0@9.4@9)` (measured 2027-01-02).
#
# A detector is safe when it is too broad: a false positive refuses a package and is
# visible, a false negative ships the address. So what the program says by itself is not
# cut out of the pattern but listed in OWN_STRINGS, each line compared whole.
LEAK_PATTERN="[^[:space:]@]+@([^[:space:]@]+\.[[:alpha:]]{2,}|\[[^]]+\])"
HOME_PATTERN="/Users/[^/]+/"

# The addresses of the repository that CodexPluginFace.swift compares a marketplace with.
OWN_STRINGS="git@github.com:zyuzka/hats
ssh://git@github.com/zyuzka/hats"

# grep exits 1 when it finds nothing, which is the good case, and 2 when it could not search
# at all. Only 1 is tolerated: a failed search must not read as "no leaks".
searchLines() {
    local status=0
    grep "$@" || status=$?
    (( status <= 1 ))
}

# The lines with an address, a home path of any account, or the home of this machine, which
# can lie outside /Users. Each line once, though the patterns overlap.
findLeaks() {
    local lines="$1" emails homes own
    emails=$(searchLines -E "$LEAK_PATTERN" <<< "$lines") || return 1
    emails=$(searchLines -vxF "$OWN_STRINGS" <<< "$emails") || return 1
    homes=$(searchLines -E "$HOME_PATTERN" <<< "$lines") || return 1
    own=$(searchLines -F "$HOME/" <<< "$lines") || return 1
    printf '%s\n%s\n%s\n' "$emails" "$homes" "$own" | sed '/^[[:space:]]*$/d' | sort -u
}

refuseLeaks() {
    local program="$1" lines leaks
    if ! lines=$(strings -a "$program"); then
        echo "cannot read strings from the bundle binary — refusing to package" >&2
        return 1
    fi
    if ! leaks=$(findLeaks "$lines"); then
        echo "leak check could not search the bundle — refusing to package on a count nothing measured" >&2
        return 1
    fi
    [[ -z "$leaks" ]] && return 0
    echo "refusing to package: found $(wc -l <<< "$leaks" | tr -d '[:space:]') distinct strings carrying a home path or an email address" >&2
    echo "inspect with:" >&2
    printf '  strings -a %q | grep -E %q\n' "$program" "$LEAK_PATTERN" "$program" "$HOME_PATTERN" >&2
    printf '  strings -a %q | grep -F %q\n' "$program" "$HOME/" >&2
    return 1
}
