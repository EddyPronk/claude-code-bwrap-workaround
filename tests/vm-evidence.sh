#!/bin/bash
# vm-evidence.sh — record evidence/apparmor-profile.log and evidence/unix-socket-escape.log in the
# test VM (tests/vm-ubuntu2604), from the host. Before: the VM is running, the test user is signed in
# to Claude Code, python3-seccomp is installed, this repo is in the test user's home folder as
# ~/claude-code-bwrap-workaround, and neither workaround is in place (the wrapper not installed,
# sandbox.bwrapPath unset). It reboots the VM once, and leaves AppArmor stock, the wrapper uninstalled
# and sandbox.bwrapPath unset. The test user's home folder is written as
# /home/ubuntu in the logs.
#   bash tests/vm-evidence.sh
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
vm() { "$repo/tests/vm-ubuntu2604" ssh "$@"; }
user=$(vm epronk 'id -un')
in_vm=claude-code-bwrap-workaround
anon() { sed "s|/home/$user|/home/ubuntu|g; s|$user $user|ubuntu ubuntu|g"; }
admin() {   # apply|revert|status [STEP]: tests/apparmor-profile.sh as the admin user
    echo "== ${2:+$2 }sudo bash tests/apparmor-profile.sh $1 (as ubuntu)"
    vm ubuntu "sudo bash -s $1" <"$repo/tests/apparmor-profile.sh"
}
bwrap_path() {   # set WRAPPER | unset | get: bwrap-path.sh as the admin user (Claude Code 2.1.346+)
    [ "$1" = get ] || echo "== sudo ./bwrap-path.sh $* (as ubuntu)"
    vm ubuntu "sudo bash -s $*" <"$repo/bwrap-path.sh"
}
as_user() { vm "$user" "bash -l ~/$in_vm/tests/$1 $(printf %q "$2") 2>&1"; echo "exit $?"; }
reboot_vm() {
    local old new
    old=$(vm ubuntu 'cat /proc/sys/kernel/random/boot_id')
    vm ubuntu 'sudo systemctl reboot' >/dev/null 2>&1
    for _ in $(seq 1 120); do
        new=$(timeout 15 "$repo/tests/vm-ubuntu2604" ssh ubuntu 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)   # a connection made as it goes down can hang
        [ -n "$new" ] && [ "$new" != "$old" ] && return 0
        sleep 3
    done
    echo "vm-evidence.sh: no new boot after 6 minutes" >&2; exit 1
}
CAPS='bwrap --unshare-user --uid 0 --cap-add ALL --dev-bind / / --proc /proc sh -c "
        unshare -m sh -c \"mount -t tmpfs t /mnt && echo new mount ns + tmpfs mount: ok\"
        unshare -n sh -c \"ip link add d0 type dummy && echo netns + create interface: ok\"
        unshare -Ur sh -c \"cat /proc/self/attr/current; grep CapEff /proc/self/status\""'
caps() {   # what any user's bwrap may do, outside Claude Code
    vm "$user" "$CAPS 2>&1; echo '-- unshare -Ur without bwrap:'; unshare -Ur true 2>&1 || true" | sed 's/^/   /'
}

[ "$(vm "$user" 'bash -lc "command -v bwrap"')" = /usr/bin/bwrap ] \
    || { echo "vm-evidence.sh: the wrapper is installed in the VM; uninstall it first" >&2; exit 1; }
[ -z "$(bwrap_path get)" ] || { echo "vm-evidence.sh: sandbox.bwrapPath is set in the VM; unset it first" >&2; exit 1; }

{
    echo "# tests/vm-evidence.sh, $(date -u +%Y-%m-%d)"
    as_user verify-apparmor-profile.sh "1. stock AppArmor (before)"
    echo; admin apply 2.
    echo; as_user verify-apparmor-profile.sh "3. after apply"
    reboot_vm
    echo; echo "== 4. after a reboot ($(vm ubuntu 'uptime -p'))"
    as_user verify-apparmor-profile.sh "4. after a reboot"
    echo; admin revert 5.
    echo; as_user verify-apparmor-profile.sh "6. after revert"
    echo
    echo "== 7. what the change opens for any user's bwrap, outside Claude Code (as the unprivileged test user)"
    echo "\$ $CAPS" | sed 's/^ \{8\}/    /'
    echo "-- stock AppArmor"; caps
    admin apply >/dev/null; echo "-- after apparmor-profile.sh apply"; caps
    admin revert | sed -n 2p
} 2>&1 | anon | tee "$repo/evidence/apparmor-profile.log"

{
    echo "# tests/vm-evidence.sh, $(date -u +%Y-%m-%d)"
    admin apply
    echo; as_user verify-unix-socket-escape.sh "filters from Claude Code's own helper (AppArmor profile applied)"
    echo; admin revert
    echo; echo "== ./install.sh (this repo's workaround; stock AppArmor;" \
        "python3-seccomp $(vm ubuntu "dpkg-query -W -f '\${Version}' python3-seccomp"))"
    vm "$user" "~/$in_vm/install.sh" 2>&1 | head -1
    bwrap_path set "$(vm "$user" 'echo $HOME')/.local/bin/bwrap"
    echo; as_user verify-unix-socket-escape.sh "filters from this repo's workaround (stock AppArmor)"
    echo; bwrap_path unset
    vm "$user" "~/$in_vm/install.sh --uninstall" 2>&1 | head -1
} 2>&1 | anon | tee "$repo/evidence/unix-socket-escape.log"
