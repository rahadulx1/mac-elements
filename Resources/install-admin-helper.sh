#!/bin/bash -p
# One-time setup for passwordless cleaning. Run as root (from the Cleaner's single password prompt).
#
#   install-admin-helper.sh install <clean-admin.sh> <user>
#       Copies clean-admin.sh to a root-owned helper and adds a sudoers rule that lets <user> run
#       exactly that helper as root without a password. The helper re-checks every path itself and
#       refuses Time Machine snapshots under sudo.
#   install-admin-helper.sh uninstall
#       Removes both.
unset -f cd pwd dirname basename printf install rm mkdir mv 2>/dev/null
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
set -u

# Test hooks: destinations and visudo can be redirected, but never when running as root.
if [ "$EUID" -eq 0 ]; then
    HELPER_DIR=/Library/PrivilegedHelperTools
    SUDOERS_DIR=/private/etc/sudoers.d
    VISUDO=/usr/sbin/visudo
    OWNER=(-o root -g wheel)
else
    HELPER_DIR=${HELPER_DIR:?}
    SUDOERS_DIR=${SUDOERS_DIR:?}
    VISUDO=${VISUDO:-/usr/sbin/visudo}
    OWNER=()
fi
HELPER="$HELPER_DIR/com.local.elements.clean-admin.sh"
RULE="$SUDOERS_DIR/com.local.elements"

case "${1:-}" in
    install)
        src="${2:-}" user="${3:-}"
        [ -f "$src" ] && [ ! -L "$src" ] || { echo "install-admin-helper: no script" >&2; exit 1; }
        # A plain account name only (no sudoers syntax: spaces, %, commas, ALL, …).
        if ! [[ "$user" =~ ^[a-z_][a-z0-9_.-]{0,31}$ ]] || [ "$user" = "root" ]; then
            echo "install-admin-helper: bad user name" >&2; exit 1
        fi
        /bin/mkdir -p "$HELPER_DIR" "$SUDOERS_DIR" || exit 1
        tmp_helper="$HELPER.new.$$"
        /usr/bin/install ${OWNER[@]+"${OWNER[@]}"} -m 0755 "$src" "$tmp_helper" || exit 1
        /bin/mv -f "$tmp_helper" "$HELPER" || { /bin/rm -f "$tmp_helper"; exit 1; }
        tmp_rule="$SUDOERS_DIR/.com.local.elements.$$"
        /bin/rm -f "$tmp_rule"
        printf '%s ALL=(root) NOPASSWD: %s\n' "$user" "$HELPER" > "$tmp_rule" || exit 1
        /bin/chmod 0440 "$tmp_rule"
        [ "$EUID" -eq 0 ] && /usr/sbin/chown root:wheel "$tmp_rule"
        if ! "$VISUDO" -cf "$tmp_rule" >/dev/null; then
            /bin/rm -f "$tmp_rule"; echo "install-admin-helper: sudoers rule rejected" >&2; exit 1
        fi
        /bin/mv -f "$tmp_rule" "$RULE" || { /bin/rm -f "$tmp_rule"; exit 1; }
        ;;
    uninstall)
        /bin/rm -f "$RULE" "$HELPER"
        ;;
    *)
        echo "usage: install-admin-helper.sh install <clean-admin.sh> <user> | uninstall" >&2; exit 2 ;;
esac
exit 0
