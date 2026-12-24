#!/bin/bash
# bwrap-path.sh — point Claude Code at the wrapper with the managed setting sandbox.bwrapPath.
# Claude Code 2.1.346 and later run /usr/bin/bwrap by its absolute path instead of finding bwrap on
# PATH, so the wrapper in ~/.local/bin isn't used unless this setting names it. It's a managed-only
# setting, so this needs an admin, once. Only sandbox.bwrapPath in the managed settings file changes;
# every other setting in it is kept.
#
#   sudo ./bwrap-path.sh set [WRAPPER]   WRAPPER defaults to the invoking user's ~/.local/bin/bwrap
#   sudo ./bwrap-path.sh unset
#   ./bwrap-path.sh status               what Claude Code will run as bwrap
#   ./bwrap-path.sh get                  just the value (empty if unset)
#
# CLAUDE_MANAGED_SETTINGS overrides the file (for the tests).
set -euo pipefail
FILE=${CLAUDE_MANAGED_SETTINGS:-/etc/claude-code/managed-settings.json}
OURS=https://github.com/EddyPronk/claude-code-bwrap-workaround   # in our wrapper's header

edit() {   # OP [VALUE]: get | set VALUE | unset, on $FILE, keeping everything else in it
    /usr/bin/python3 -I - "$FILE" "$@" <<'PY'
import json, os, sys, tempfile
f, op, val = sys.argv[1], sys.argv[2], (sys.argv[3] if len(sys.argv) > 3 else None)
try:
    with open(f) as h:
        d = json.load(h)
except FileNotFoundError:
    d = None
if op == "get":
    print(((d or {}).get("sandbox") or {}).get("bwrapPath", ""))
    sys.exit(0)
if d is None:
    if op == "unset":
        print(f"sandbox.bwrapPath was not set ({f} doesn't exist)")
        sys.exit(0)
    d = {}
sb = d.setdefault("sandbox", {})
old = sb.get("bwrapPath")
if op == "set":
    sb["bwrapPath"] = val
else:
    sb.pop("bwrapPath", None)
    if not sb:
        del d["sandbox"]
if not d:
    os.remove(f)
    print(f"sandbox.bwrapPath unset (was {old}); {f} is now empty, removed")
    sys.exit(0)
os.makedirs(os.path.dirname(f), mode=0o755, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(f), prefix=".managed-settings.")
with os.fdopen(fd, "w") as h:
    json.dump(d, h, indent=2)
    h.write("\n")
os.chmod(tmp, 0o644)   # Claude Code reads it as the user
os.replace(tmp, f)
print(f"sandbox.bwrapPath: {old or 'unset'} -> {sb.get('bwrapPath', 'unset')} ({f})")
PY
}

case ${1:-status} in
set)
    if [ -n "${2:-}" ]; then wrapper=$2
    else
        home=$(getent passwd "${SUDO_USER:-$(id -un)}" | cut -d: -f6)
        wrapper=$home/.local/bin/bwrap
    fi
    case $wrapper in /*) ;; *) echo "bwrap-path.sh: give an absolute path, not $wrapper" >&2; exit 1 ;; esac
    # Only this workaround's wrapper: the setting decides what runs every sandboxed command.
    grep -qF "$OURS" "$wrapper" 2>/dev/null \
        || { echo "bwrap-path.sh: $wrapper isn't this workaround's wrapper (run ./install.sh as that user first)" >&2; exit 1; }
    edit set "$wrapper"
    ;;
unset) edit unset ;;
get) edit get ;;
status)
    v=$(edit get)
    if [ -n "$v" ]; then echo "sandbox.bwrapPath = $v ($FILE): Claude Code 2.1.346+ runs that as bwrap"
    else echo "sandbox.bwrapPath unset ($FILE): Claude Code 2.1.346+ runs /usr/bin/bwrap"; fi
    ;;
*) echo "usage: $0 set [WRAPPER] | unset | status | get" >&2; exit 2 ;;
esac
