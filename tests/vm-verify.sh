#!/bin/bash
# vm-verify.sh — record evidence/verify.log in the test VM (tests/vm-ubuntu2604), from the host: the
# steps of tests/verify.sh as the test user, its admin steps (bwrap-path.sh) as the VM's admin user,
# since the test user has no sudo. Before: the VM is running, the test user is signed in to Claude
# Code, python3-seccomp is installed, this repo is in the test user's home folder as
# ~/claude-code-bwrap-workaround, the wrapper isn't installed and sandbox.bwrapPath is unset. Leaves it
# that way. The test user's home folder is written as /home/ubuntu in the log.
#   bash tests/vm-verify.sh
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
vm() { "$repo/tests/vm-ubuntu2604" ssh "$@"; }
user=$(vm epronk 'id -un')
home=$(vm "$user" 'echo $HOME')
in_vm=claude-code-bwrap-workaround
anon() { sed "s|/home/$user|/home/ubuntu|g; s|$user $user|ubuntu ubuntu|g"; }
failed=0
step() { vm "$user" "bash -l ~/$in_vm/tests/verify.sh $1 2>&1" || failed=1; }
as_user() { echo "== ./$* (as the test user)"; vm "$user" "bash -l ~/$in_vm/$* 2>&1"; }   # SCRIPT [ARG]
admin() {   # bwrap-path.sh ARGS as the admin user (the script on stdin: it needn't be in the VM for them)
    echo "== sudo ./bwrap-path.sh $* (as the admin user)"
    vm ubuntu "sudo bash -s $*" <"$repo/bwrap-path.sh" || failed=1
}

[ "$(vm "$user" 'bash -lc "command -v bwrap"')" = /usr/bin/bwrap ] && [ -z "$(admin get 2>/dev/null | tail -n +2)" ] \
    || { echo "vm-verify.sh: the wrapper is installed or sandbox.bwrapPath is set in the VM; undo that first" >&2; exit 1; }

{
    echo "# tests/vm-verify.sh, $(date -u +%Y-%m-%d); $(vm "$user" 'lsb_release -ds; uname -r; bwrap --version' | paste -sd ';' | sed 's/;/; /g')"
    step before
    echo; as_user install.sh
    echo; step path-only
    echo; admin set "$home/.local/bin/bwrap"
    echo; step bwrap-path
    echo; admin unset
    as_user install.sh --uninstall
    echo; step allow-all
    echo
    if [ $failed = 0 ]; then echo "vm-verify.sh: all checks passed"; else echo "vm-verify.sh: some checks FAILED"; fi
} 2>&1 | anon | tee "$repo/evidence/verify.log"
grep -q '^vm-verify.sh: all checks passed' "$repo/evidence/verify.log"
