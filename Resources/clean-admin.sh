#!/bin/bash
# Elements admin-side remover. Run as root by the Cleaner via one osascript
# "with administrator privileges" call:  /bin/bash clean-admin.sh <manifest>
#
# The manifest has one entry per line:  rm<TAB><absolute path>  or  snapshot<TAB><date>.
# Every entry is re-checked here against fixed prefixes (mirrors PathRules.adminPrefixes);
# anything else is echoed to stderr as "rejected: <line>". Always exits 0.
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

# Test hooks: RM / TMUTIL may point at recording stubs, but never when running as root.
if [ "$EUID" -eq 0 ]; then
    RM=/bin/rm
    TMUTIL=/usr/bin/tmutil
else
    RM=${RM:-/bin/rm}
    TMUTIL=${TMUTIL:-/usr/bin/tmutil}
fi

reject() { printf 'rejected: %s\t%s\n' "$1" "$2" >&2; }

# Strictly below an allowed prefix. "Install macOS" must be a direct child named *.app.
allowed() {
    case "$1" in
        /Library/Caches/?*|/Library/Logs/?*|/private/var/log/?*|/Library/Updates/?*) return 0 ;;
        "/Applications/Install macOS "?*.app)
            case "${1#/Applications/}" in */*) return 1 ;; esac
            return 0 ;;
    esac
    return 1
}

denied() {
    case "$1" in
        /System|/System/*|/usr|/usr/*|/bin|/bin/*|/sbin|/sbin/*|/private/var/db|/private/var/db/*) return 0 ;;
        /private/var/vm|/private/var/vm/*|/Library/Apple|/Library/Apple/*) return 0 ;;
        *.app/Contents|*.app/Contents/*) return 0 ;;
    esac
    return 1
}

# Absolute, no empty / "." / ".." components, no trailing slash, no control characters.
well_formed() {
    case "$1" in
        /*) ;;
        *) return 1 ;;
    esac
    case "$1/" in
        *//*|*/./*|*/../*) return 1 ;;
    esac
    case "$1" in
        *[[:cntrl:]]*) return 1 ;;
    esac
    return 0
}

check_rm() {
    local p="$1"
    well_formed "$p" || return 1
    allowed "$p" || return 1
    denied "$p" && return 1
    # Resolve the parent (catches a symlinked parent) and check the result again.
    local parent="${p%/*}" base="${p##*/}" resolved
    [ -n "$base" ] || return 1
    resolved=$(cd -P -- "${parent:-/}" 2>/dev/null && pwd -P) || return 1
    [ "$resolved" = "/" ] && resolved=""
    allowed "$resolved/$base" || return 1
    denied "$resolved/$base" && return 1
    return 0
}

manifest="${1:-}"
if [ -z "$manifest" ] || [ ! -f "$manifest" ] || [ -L "$manifest" ]; then
    echo "clean-admin: no manifest" >&2
    exit 0
fi

while IFS=$'\t' read -r verb arg || [ -n "${verb:-}" ]; do
    verb="${verb:-}"; arg="${arg:-}"
    [ -z "$verb" ] && [ -z "$arg" ] && continue
    case "$arg" in
        -*|*$'\t'*) reject "$verb" "$arg"; continue ;;
    esac
    case "$verb" in
        rm)
            if check_rm "$arg"; then
                "$RM" -rf -- "$arg"
            else
                reject "$verb" "$arg"
            fi ;;
        snapshot)
            if [[ "$arg" =~ ^[0-9][0-9-]*$ ]]; then
                "$TMUTIL" deletelocalsnapshots "$arg"
            else
                reject "$verb" "$arg"
            fi ;;
        *)
            reject "$verb" "$arg" ;;
    esac
done < "$manifest"
exit 0
