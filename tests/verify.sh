#!/bin/bash
# verify.sh — reproduce the evidence on an Ubuntu 26.04 machine (we use a fresh VM), as a user who has
# signed in to Claude Code, after an admin ran `sudo apt install bubblewrap socat python3-seccomp`.
#
# Claude Code runs in a new empty folder, with its sandbox settings given on the command line
# (--settings), so no settings file of the user's or a project's changes the result. allowUnsandboxedCommands
# is false: nothing can run outside the sandbox.
#
#   1. without the workaround: probe.py and ps in Claude Code's sandbox (expected: the apply-seccomp error)
#   2. ./install.sh, the wrapper on PATH only (expected on 2.1.346 and later: the same error, because
#      Claude Code runs /usr/bin/bwrap by its absolute path)
#   3. an admin sets the managed sandbox.bwrapPath to the wrapper (sudo ./bwrap-path.sh set): the same
#      (expected: every probed filter rule refuses, threads and fork work)
#   4. for comparison: allowAllUnixSockets on, without the workaround (expected: no filter)
#   Afterwards the workaround is uninstalled and sandbox.bwrapPath unset, as before step 1.
#
# Each step checks Claude Code's own record of the tool results (stream-json, via tests/results.py),
# not the model's summary of them. Exit status 0 only if every check passes.
#   bash tests/verify.sh 2>&1 | tee verify.log       all steps; the admin steps run with sudo
#   bash tests/verify.sh before|path-only|bwrap-path|allow-all
#       one step, without the install or admin steps around it (tests/vm-verify.sh runs the steps
#       this way, doing the admin steps as the VM's admin user)
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$HOME/verify-work.XXXXXX")
RESULTS=$(mktemp)
trap 'rm -rf "$work" "$RESULTS"' EXIT
cd "$work" || exit 1
failed=0
BIN=$HOME/.local/bin/bwrap

settings() {   # true|false: the sandbox settings for one run, with allowAllUnixSockets as given
    echo "{\"sandbox\": {\"enabled\": true, \"autoAllowBashIfSandboxed\": true,
      \"allowUnsandboxedCommands\": false, \"network\": {\"allowAllUnixSockets\": $1}}}"
}
run() {   # LABEL ALLOW_ALL_UNIX_SOCKETS: Claude Code runs probe.py and ps; their results go to $RESULTS
    hash -r
    echo "== $1 (bwrap on PATH: $(command -v bwrap); managed sandbox.bwrapPath:" \
        "$("$repo/bwrap-path.sh" get | grep . || echo unset); allowAllUnixSockets: $2)"
    claude -p "Run these Bash commands in the sandbox, one at a time. (1) python3 $repo/probe.py (2) ps -eo pid,ppid,comm" \
        --settings "$(settings "$2")" --model haiku --permission-mode default \
        --output-format stream-json --verbose </dev/null 2>&1 \
        | python3 -I "$repo/tests/results.py" | tee "$RESULTS"
}
expect() {   # PATTERN...: each must match a line of the results (extended regex)
    if ! grep -q '^\$ ' "$RESULTS"; then echo "  FAIL: no command ran"; failed=1; return; fi
    for p in "$@"; do
        if grep -qE -- "$p" "$RESULTS"; then echo "  pass: $p"; else echo "  FAIL: $p"; failed=1; fi
    done
}
state() {   # INSTALLED(yes|no) BWRAP_PATH(ours|unset): refuse to run a step from the wrong state
    local i=no m
    [ -e "$BIN" ] && i=yes
    m=$("$repo/bwrap-path.sh" get)
    case $m in "") m=unset ;; "$BIN") m=ours ;; esac
    [ "$i $m" = "$1 $2" ] && return 0
    echo "  FAIL: this step needs the wrapper installed: $1, sandbox.bwrapPath: $2 (now: $i, $m)"
    failed=1; return 1
}
admin() { echo "== sudo ./bwrap-path.sh $*"; sudo "$repo/bwrap-path.sh" "$@"; }

FILTERED=("^Seccomp: 2 "
    "^socket\(AF_UNIX\) +EPERM" "^socket\(AF_VSOCK\) +EPERM" "^socket\(AF_INET\) +ok" "^socketpair\(AF_UNIX\) +ok"
    "^io_uring_setup +EPERM" "^io_uring_enter +EPERM" "^io_uring_register +EPERM"
    "^unshare\(CLONE_NEWUSER\) +EPERM" "^unshare\(CLONE_NEWNS\) +EPERM" "^unshare\(UNSHARE_EMPTY_MNTNS\) +EPERM"
    "^clone\(CLONE_NEWUSER\) +EPERM" "^clone\(CLONE_NEWNS\) +EPERM" "^clone3 +ENOSYS"
    "^setns +EPERM" "^mount +EPERM" "^umount2 +EPERM" "^pivot_root +EPERM" "^open_tree +EPERM"
    "^move_mount +EPERM" "^fsopen +EPERM" "^fsconfig +EPERM" "^fsmount +EPERM" "^fspick +EPERM"
    "^mount_setattr +EPERM" "^open_tree_attr +EPERM" "^a thread .* ok" "^fork +ok")
step() {
    case $1 in
    before) state no unset || return
        run "1. without the workaround" false
        expect "apply-seccomp: write /proc/self/setgroups" ;;
    path-only) state yes unset || return
        run "2. the wrapper on PATH only" false
        expect "apply-seccomp: write /proc/self/setgroups" ;;
    bwrap-path) state yes ours || return
        run "3. with the workaround (sandbox.bwrapPath)" false
        expect "${FILTERED[@]}" ;;
    allow-all) state no unset || return
        run "4. allowAllUnixSockets" true
        expect "^Seccomp: 0 " "^socket\(AF_UNIX\) +ok" "^io_uring_setup +ok" ;;
    *) echo "usage: $0 [before|path-only|bwrap-path|allow-all]" >&2; exit 2 ;;
    esac
}

echo "Claude Code: $(claude --version 2>&1)"
echo "python3-seccomp (isolated mode): $(/usr/bin/python3 -I -c 'import seccomp; print("loads")' 2>&1 | tail -n 1)"
if [ $# -gt 0 ]; then
    step "$1"
else
    [ -n "$("$repo/bwrap-path.sh" get)" ] && admin unset
    "$repo/install.sh" --uninstall >/dev/null 2>&1
    step before
    echo "== ./install.sh"; "$repo/install.sh" 2>&1
    step path-only
    admin set "$BIN"
    step bwrap-path
    echo "== 4. for comparison: allowAllUnixSockets, without the workaround"
    admin unset; "$repo/install.sh" --uninstall
    step allow-all
fi

echo
if [ $failed = 0 ]; then echo "verify.sh: all checks passed"; else echo "verify.sh: some checks FAILED"; fi
exit $failed
