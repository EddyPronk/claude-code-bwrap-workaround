#!/bin/bash
# apparmor-profile.sh — the other workaround in anthropics/claude-code#43454 (issuecomment-7546575532):
# disable Ubuntu's bwrap-userns-restrict profile and load the bwrap profile from Claude Code's sandboxing
# docs instead, so bwrap's children are no longer confined by unpriv_bwrap and Claude Code's own
# apply-seccomp helper can make its nested namespaces. It changes AppArmor for every bwrap user on the
# machine. Run as an admin, on a test machine (tests/vm-ubuntu2604), with exactly the comment's steps:
#
#   sudo bash tests/apparmor-profile.sh apply    disable Ubuntu's profile, load the docs profile
#   sudo bash tests/apparmor-profile.sh revert   the comment's revert steps
#   bash tests/apparmor-profile.sh status        which profile bwrap's children run under
set -euo pipefail

PROFILE=/etc/apparmor.d/bwrap
UBUNTU=/etc/apparmor.d/bwrap-userns-restrict
DISABLED=/etc/apparmor.d/disable/bwrap-userns-restrict

status() {   # the comment's check: "bwrap (unconfined)" = active, "bwrap//&unpriv_bwrap" = Ubuntu's
    echo "bwrap's child runs as: $(bwrap --ro-bind / / --dev /dev --proc /proc --unshare-user \
        cat /proc/self/attr/current 2>&1)"
    echo "$PROFILE: $([ -f "$PROFILE" ] && echo present || echo absent);" \
        "$DISABLED: $([ -L "$DISABLED" ] && echo present || echo absent);" \
        "apparmor_restrict_unprivileged_userns=$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns)"
}

case ${1:-status} in
apply)
    [ "$(id -u)" = 0 ] || { echo "apply needs root: sudo bash $0 apply" >&2; exit 1; }
    cat >"$PROFILE" <<'EOF'
abi <abi/4.0>,
include <tunables/global>

profile bwrap /usr/bin/bwrap flags=(unconfined) {
  userns,
  include if exists <local/bwrap>
}
EOF
    apparmor_parser -Q "$PROFILE"
    [ -L "$DISABLED" ] || ln -s "$UBUNTU" /etc/apparmor.d/disable/
    apparmor_parser -R <"$UBUNTU"     # on stdin: with the path, it's ignored once disabled
    apparmor_parser -r "$PROFILE"
    status
    ;;
revert)
    [ "$(id -u)" = 0 ] || { echo "revert needs root: sudo bash $0 revert" >&2; exit 1; }
    [ -f "$PROFILE" ] && apparmor_parser -R "$PROFILE" || true
    rm -f "$PROFILE" "$DISABLED"
    apparmor_parser -r "$UBUNTU"
    status
    ;;
status) status ;;
*) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
