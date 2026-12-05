#!/usr/bin/env python3
"""Keep the bb-box project image agent-policy in step with agent-policy.py.

The image runs agent-policy.py for the box user, and its Codex system hook
step as root, on every new Linux box of every BB project, so new boxes start
with blocking question tools off.
This rebuilds the image's script from agent-policy.py next to this file and
sets the image again when the script changed or a project is missing.
It changes nothing when the image is current.

Run it on the machine BB's server runs on (bb reads image files there),
as the user that runs bb: python3 -I agent-policy-image.py [--check]
--check reports and changes nothing (exit 1 if the image is out of step).
"""
import json
import pathlib
import subprocess
import sys

NAME = "agent-policy"
KINDS = ["linux", "linux-desktop", "linux-desktop-cpu", "linux-desktop-wayland-cpu",
         "linux-arm64", "linux-arm64-desktop-cpu"]
POLICY = pathlib.Path(__file__).resolve().with_name("agent-policy.py")
OUT = pathlib.Path.home() / "agent-policy"


def bb(*args):
    return subprocess.run(["bb", *args], check=True, capture_output=True, text=True).stdout


def build():
    setup = "\n".join([
        "#!/bin/sh",
        "# Turn off agents' blocking question tools for the box user (from ahkohd/dotfiles scripts/agent-policy.py).",
        "set -eu",
        "install -d -m 755 /usr/local/share/agent-policy",
        "cat > /usr/local/share/agent-policy/agent-policy.py <<'AGENT_POLICY_EOF'",
        POLICY.read_text().rstrip("\n"),
        "AGENT_POLICY_EOF",
        "chmod 755 /usr/local/share/agent-policy/agent-policy.py",
        "python3 -I /usr/local/share/agent-policy/agent-policy.py --codex-system",
        "for u in box; do",
        '  h=$(getent passwd "$u" | cut -d: -f6) || continue',
        '  [ -n "$h" ] && [ -d "$h" ] || continue',
        '  runuser -u "$u" -- env HOME="$h" python3 -I /usr/local/share/agent-policy/agent-policy.py --all',
        "done",
    ]) + "\n"
    check = "\n".join([
        "#!/bin/sh",
        "set -eu",
        "python3 -I /usr/local/share/agent-policy/agent-policy.py --check --all",
    ]) + "\n"
    return setup, check


def main():
    check_only = "--check" in sys.argv[1:]
    setup, check = build()
    projects = json.loads(bb("project", "list", "--json"))
    if isinstance(projects, dict):
        projects = projects.get("projects", [])
    ids = [p["id"] for p in projects]
    current = json.loads(bb("box", "image", "list", "--json")).get(NAME) or {}

    stale = []
    if current.get("script") != setup or current.get("check") != check:
        stale.append("script changed")
    missing = [i for i in ids if i not in current.get("projects", [])]
    if missing:
        stale.append(f"{len(missing)} projects missing")
    if sorted(current.get("kinds", [])) != sorted(KINDS):
        stale.append("kinds differ")
    if not stale:
        print(f"image {NAME}: current ({len(ids)} projects)")
        return 0
    if check_only:
        print(f"image {NAME}: out of step: {', '.join(stale)}")
        return 1

    OUT.mkdir(exist_ok=True)
    (OUT / "box-setup.sh").write_text(setup)
    (OUT / "box-check.sh").write_text(check)
    print(bb("box", "image", "set", NAME, "--kinds", ",".join(KINDS),
             "--script-file", str(OUT / "box-setup.sh"), "--check-file", str(OUT / "box-check.sh"),
             "--project", ",".join(ids)).strip())
    print(f"image {NAME}: updated ({', '.join(stale)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
