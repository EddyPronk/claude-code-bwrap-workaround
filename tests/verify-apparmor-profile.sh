#!/bin/bash
# verify-apparmor-profile.sh — measure the AppArmor workaround (tests/apparmor-profile.sh) with the same
# probe as verify.sh: Claude Code's own apply-seccomp helper, with this repo's wrapper NOT installed.
# Run as the signed-in test user, after an admin ran `sudo bash tests/apparmor-profile.sh apply`
# (and again after a reboot, to check it persists):
#   bash tests/verify-apparmor-profile.sh LABEL 2>&1 | tee LOG
#
# Besides the probe it records what only the real helper does: a nested PID namespace (the command
# can't see bwrap, the shell or the socat bridges) and user.max_user_namespaces=0 inside.
# Checks Claude Code's own record of the tool results (stream-json, via tests/results.py).
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
label=${1:-run}
work=$(mktemp -d "$HOME/verify-work.XXXXXX")
RESULTS=$(mktemp)
trap 'rm -rf "$work" "$RESULTS"' EXIT
cd "$work" || exit 1
failed=0

expect() {   # PATTERN...: each must match a line of the results (extended regex)
    if ! grep -q '^\$ ' "$RESULTS"; then echo "  FAIL: no command ran"; failed=1; return; fi
    for p in "$@"; do
        if grep -qE -- "$p" "$RESULTS"; then echo "  pass: $p"; else echo "  FAIL: $p"; failed=1; fi
    done
}
expect_not() {   # PATTERN...: none may match
    grep -q '^\$ ' "$RESULTS" || return 0   # expect has reported it already
    for p in "$@"; do
        if grep -qE -- "$p" "$RESULTS"; then echo "  FAIL: matches $p"; failed=1; else echo "  pass: no $p"; fi
    done
}

command -v claude >/dev/null || { echo "claude isn't on PATH (from SSH: bash -l $0)"; exit 1; }
hash -r
echo "== $label"
echo "Claude Code: $(claude --version 2>&1); kernel $(uname -r); $(bwrap --version)"
echo "bwrap resolves to: $(command -v bwrap)"
bash "$repo/tests/apparmor-profile.sh" status
if [ "$(command -v bwrap)" != /usr/bin/bwrap ]; then
    echo "FAIL: this repo's wrapper is installed; './install.sh --uninstall' first"; exit 1
fi

settings='{"sandbox": {"enabled": true, "autoAllowBashIfSandboxed": true, "failIfUnavailable": true,
  "allowUnsandboxedCommands": false, "network": {"allowAllUnixSockets": false}}}'
claude -p "Run these Bash commands in the sandbox, one at a time. (1) python3 $repo/probe.py (2) ps -eo pid,ppid,comm (3) cat /proc/sys/user/max_user_namespaces" \
    --settings "$settings" --model haiku --permission-mode default \
    --output-format stream-json --verbose </dev/null 2>&1 \
    | python3 -I "$repo/tests/results.py" | tee "$RESULTS"

# The helper's own filters; which rules a given Claude Code version ships may differ, so the full
# probe output above is the record, and these are the rules every version since 2.1.92 has had.
expect "^Seccomp: 2 " "^socket\(AF_UNIX\) +EPERM" "^socket\(AF_INET\) +ok" \
    "^io_uring_setup +EPERM" "^a thread .* ok" "^fork +ok" "^0$"
expect_not "apply-seccomp:" "dangerouslyDisableSandbox" " socat$" " bwrap$"

echo
if [ $failed = 0 ]; then echo "verify-apparmor-profile.sh: all checks passed"; else echo "verify-apparmor-profile.sh: some checks FAILED"; fi
exit $failed
