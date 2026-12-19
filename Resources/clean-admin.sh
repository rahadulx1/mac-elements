#!/bin/bash -p
# Elements admin-side remover. Run as root by the Cleaner, either via one osascript
# "with administrator privileges" call (/bin/bash -p clean-admin.sh <manifest>), or, once the
# one-time setup is done, passwordless via sudo as the root-owned copy in /Library/PrivilegedHelperTools.
# Under sudo (SUDO_UID set) Time Machine snapshots are refused: they always need the password.
#
# The manifest has one entry per line:  rm<TAB><absolute path>, snapshot<TAB><date>, or purge<TAB>memory.
# Every entry is re-checked here against fixed prefixes (mirrors PathRules.adminPrefixes);
# anything else is echoed to stderr as "rejected: <line>". Always exits 0.
# Invoked as `/bin/bash -p` with a minimal environment; the lines below are defence in depth.
unset -f cd pwd dirname basename printf 2>/dev/null
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
set -u

# Test hooks: RM / TMUTIL / FIND may point at recording stubs, but never when running as root.
if [ "$EUID" -eq 0 ]; then
    RM=/bin/rm
    TMUTIL=/usr/bin/tmutil
    FIND=/usr/bin/find
    PURGE=/usr/sbin/purge
else
    RM=${RM:-/bin/rm}
    TMUTIL=${TMUTIL:-/usr/bin/tmutil}
    FIND=${FIND:-/usr/bin/find}
    PURGE=${PURGE:-/usr/sbin/purge}
fi

reject() { printf 'rejected: %s\t%s\n' "$1" "$2" >&2; }

# Exactly one component below an allowed prefix (mirrors PathRules.adminPrefixes), so the
# parent is the root-owned prefix dir itself and can't be swapped by a user.
# "Install macOS" must be a direct child of /Applications named *.app.
allowed() {
    local p="$1" prefix rest
    for prefix in /Library/Caches/ /Library/Logs/ /private/var/log/ /private/var/log/asl/ /Library/Updates/; do
        case "$p" in
            "$prefix"?*)
                rest="${p#"$prefix"}"
                case "$rest" in */*) ;; *) return 0 ;; esac ;;
        esac
    done
    case "$p" in
        "/Applications/Install macOS "?*.app)
            rest="${p#/Applications/}"
            case "$rest" in */*) return 1 ;; esac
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
    local parent base="${p##*/}" resolved
    [ -n "$base" ] || return 1
    parent=$(/usr/bin/dirname -- "$p") || return 1
    resolved=$(builtin cd -P -- "$parent" 2>/dev/null && builtin pwd -P) || return 1
    [ "$resolved" = "/" ] && resolved=""
    allowed "$resolved/$base" || return 1
    denied "$resolved/$base" && return 1
    return 0
}

# Removes a checked target without crossing mount points (rm -x / find -x). A real folder owned
# by root or another system account (uid < 500) is emptied, not removed: the OS expects it to exist.
remove() {
    local p="$1" owner
    if [ -d "$p" ] && [ ! -L "$p" ]; then
        owner=$(/usr/bin/stat -f %u -- "$p" 2>/dev/null) || owner=""
        case "$owner" in
            ''|*[!0-9]*) owner=0 ;;
        esac
        if [ "$owner" -lt 500 ]; then
            "$FIND" -x "$p" -mindepth 1 -maxdepth 1 -exec "$RM" -rfx -- {} +
            return
        fi
    fi
    "$RM" -rfx -- "$p"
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
                remove "$arg"
            else
                reject "$verb" "$arg"
            fi ;;
        snapshot)
            if [ -n "${SUDO_UID-}" ]; then
                reject "$verb" "$arg"   # passwordless route: local backups need the password
            elif [[ "$arg" =~ ^[0-9][0-9-]*$ ]]; then
                "$TMUTIL" deletelocalsnapshots "$arg"
            else
                reject "$verb" "$arg"
            fi ;;
        purge)
            # macOS's own command: frees cached file memory. No arguments.
            if [ "$arg" = "memory" ]; then
                "$PURGE"
            else
                reject "$verb" "$arg"
            fi ;;
        *)
            reject "$verb" "$arg" ;;
    esac
done < "$manifest"
exit 0
