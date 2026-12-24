#!/bin/bash
# verify-unix-socket-escape.sh — why the unix filter matters: with allowAllUnixSockets (no seccomp
# filter) a sandboxed command can ask systemd, over the user's D-Bus socket, to start a process
# outside the sandbox; with the filters loaded it can't. Run as the signed-in test user, in a login
# shell (from SSH: bash -l), with the filters available: this repo's workaround installed (and, for
# Claude Code 2.1.346 and later, sandbox.bwrapPath set to it: sudo ./bwrap-path.sh set), or
# tests/apparmor-profile.sh applied.
#   bash -l tests/verify-unix-socket-escape.sh LABEL 2>&1 | tee LOG
#
# The command writes a marker file in $HOME, which the sandbox can't write to; the file exists
# afterwards only if a process outside the sandbox made it. Checks Claude Code's own record of the
# tool results (stream-json, via tests/results.py) and the file system afterwards.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
label=${1:-run}
command -v claude >/dev/null || { echo "claude isn't on PATH (from SSH: bash -l $0)"; exit 1; }
work=$(mktemp -d "$HOME/verify-work.XXXXXX")
marker=$HOME/written-from-outside-$$
RESULTS=$(mktemp)
trap 'rm -rf "$work" "$RESULTS" "$marker"' EXIT
cd "$work" || exit 1
failed=0
cat >t.sh <<EOF
grep -E '^(NSpid|Seccomp):' /proc/self/status
touch "$marker" 2>&1 || echo "sandbox can't write the marker itself"
systemd-run --user --wait -P sh -c 'grep ^NSpid: /proc/self/status; touch "$marker"'
EOF

check() {   # DESCRIPTION CONDITION...: run the test command, pass if it succeeds
    local d=$1; shift
    if "$@"; then echo "  pass: $d"; else echo "  FAIL: $d"; failed=1; fi
}
run() {   # LABEL ALLOW_ALL_UNIX_SOCKETS
    rm -f "$marker"
    echo "== $1 (bwrap on PATH: $(command -v bwrap); managed sandbox.bwrapPath:" \
        "$("$repo/bwrap-path.sh" get | grep . || echo unset); allowAllUnixSockets: $2)"
    claude -p "Run exactly this one Bash command in the sandbox: sh t.sh" \
        --settings "{\"sandbox\": {\"enabled\": true, \"autoAllowBashIfSandboxed\": true,
          \"allowUnsandboxedCommands\": false, \"network\": {\"allowAllUnixSockets\": $2}}}" \
        --model haiku --permission-mode default --output-format stream-json --verbose </dev/null 2>&1 \
        | python3 -I "$repo/tests/results.py" | tee "$RESULTS"
    echo "-- afterwards, outside: $(ls -l "$marker" 2>&1)"
    check "the command ran" grep -q '^\$ sh t.sh' "$RESULTS"
    check "the sandbox itself can't write the marker" grep -q "sandbox can't write the marker itself" "$RESULTS"
    check "no dangerouslyDisableSandbox" eval '! grep -q dangerouslyDisableSandbox "$RESULTS"'
}

hash -r
echo "== $label"
echo "Claude Code: $(claude --version 2>&1); kernel $(uname -r); $(bwrap --version)"
bash "$repo/tests/apparmor-profile.sh" status

run "a. allowAllUnixSockets" true
check "Seccomp: 0 in the sandbox" grep -qE '^Seccomp:\s+0' "$RESULTS"
check "systemd ran a process outside: the marker exists" test -e "$marker"

run "b. the filters" false
check "Seccomp: 2 in the sandbox" grep -qE '^Seccomp:\s+2' "$RESULTS"
check "the bus refused: Operation not permitted" grep -q 'Operation not permitted' "$RESULTS"
check "nothing ran outside: no marker" test ! -e "$marker"

echo
if [ $failed = 0 ]; then echo "verify-unix-socket-escape.sh: all checks passed"; else echo "verify-unix-socket-escape.sh: some checks FAILED"; fi
exit $failed
