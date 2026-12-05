#!/usr/bin/env python3
"""Turn off agents' blocking question tools on this machine.

A question tool waits for an answer with no timeout. An unattended or
orchestrating agent then stops, and messages sent to it queue behind the
question. With these tools off, agents ask in chat instead, where the person
or a parent agent reads it.

- Claude Code: adds AskUserQuestion to permissions.deny in
  ~/.claude/settings.json. A bare tool name in a deny rule removes the tool
  from Claude's context, so Claude never sees it.
- Antigravity (agy): adds a PreToolUse hook to ~/.gemini/config/hooks.json
  that denies ask_question and tells the agent to ask in its reply.
  Written only where agy is installed or ~/.gemini/config exists.
- Codex: request_user_input works only in Plan mode; a PreToolUse hook in
  the system file /etc/codex/hooks.json denies it there too. Codex trusts
  hooks from its system folder as managed, so nobody has to approve them in
  /hooks. Writing it needs root: the script uses sudo -n when it is not root,
  and reports when it cannot. Not done on Windows.
- Pi needs nothing: it has no question tool unless the ask extension in
  extensions-available is enabled.

Everything else in these files is left as it is; a changed file is backed up
next to itself first. New Linux boxes get the same through the bb-box project
image agent-policy (bb box image show agent-policy), which embeds this script;
set it again after changing this file.

Usage: python3 -I agent-policy.py [--check] [--all]
--check reports and changes nothing (exit 1 if something is missing).
--all writes the agy and Codex hooks even where those agents are not
installed yet, as box images do (--agy is an older name for it).
"""
import datetime
import json
import os
import pathlib
import shutil
import sys
import tempfile

HOME = pathlib.Path.home()
CLAUDE_SETTINGS = HOME / ".claude" / "settings.json"
CLAUDE_DENY = ["AskUserQuestion"]

AGY_HOOKS = HOME / ".gemini" / "config" / "hooks.json"
AGY_HOOK_NAME = "no-blocking-questions"
AGY_REASON = ("ask_question is turned off: it blocks the conversation until someone answers. "
              "Write the question in your reply instead, and carry on with the work you can do meanwhile.")
AGY_DECISION = json.dumps({"decision": "deny", "reason": AGY_REASON}, separators=(",", ":"))
if os.name == "nt":  # agy runs hook commands with cmd /c on Windows
    AGY_COMMAND = "echo " + AGY_DECISION
else:  # and with sh -c elsewhere
    AGY_COMMAND = "cat >/dev/null; printf '%s\\n' '" + AGY_DECISION + "'"
AGY_HOOK = {"PreToolUse": [{"matcher": "ask_question",
                            "hooks": [{"type": "command", "command": AGY_COMMAND, "timeout": 10}]}]}

CODEX_HOOKS = pathlib.Path("/etc/codex/hooks.json")
CODEX_MATCHER = "^request_user_input$"
CODEX_REASON = ("request_user_input is turned off: it blocks the conversation until someone answers. "
                "Write the question in your reply instead, and carry on with the work you can do meanwhile.")
CODEX_DECISION = json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                                                    "permissionDecision": "deny",
                                                    "permissionDecisionReason": CODEX_REASON}},
                            separators=(",", ":"))
CODEX_GROUP = {"matcher": CODEX_MATCHER,
               "hooks": [{"type": "command",
                          "command": "cat >/dev/null; printf '%s\\n' '" + CODEX_DECISION + "'",
                          "timeout": 10}]}
CODEX_DESCRIPTION = ("Owner policy: agents ask in chat, not with blocking question tools. "
                     "Managed by ahkohd/dotfiles scripts/agent-policy.py.")
ALL = "--all" in sys.argv[1:] or "--agy" in sys.argv[1:]


def load(path):
    real = path.resolve()
    if not real.exists() or not real.read_text().strip():
        return real, {}
    data = json.loads(real.read_text())
    if not isinstance(data, dict):
        raise ValueError("not a JSON object")
    return real, data


def save(real, data, new_mode=0o600):
    real.parent.mkdir(parents=True, exist_ok=True)
    if real.exists():
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        backup = real.with_name(f"{real.name}.bak-{stamp}")
        backup.write_bytes(real.read_bytes())
        os.chmod(backup, 0o600)
    mode = real.stat().st_mode & 0o777 if real.exists() else new_mode
    fd, tmp = tempfile.mkstemp(dir=real.parent, prefix=f".{real.stem}.", suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, real)


def claude(check):
    real, data = load(CLAUDE_SETTINGS)
    deny = data.setdefault("permissions", {}).setdefault("deny", [])
    missing = [t for t in CLAUDE_DENY if t not in deny]
    if not missing:
        return "claude: in place"
    if check:
        return "claude: MISSING deny " + ", ".join(missing)
    deny.extend(missing)
    save(real, data)
    return "claude: added deny " + ", ".join(missing)


def agy(check):
    if not ALL and not (shutil.which("agy") or AGY_HOOKS.parent.is_dir()):
        return "agy: not installed"
    real, data = load(AGY_HOOKS)
    if data.get(AGY_HOOK_NAME) == AGY_HOOK:
        return "agy: in place"
    if check:
        return "agy: MISSING hook " + AGY_HOOK_NAME
    data[AGY_HOOK_NAME] = AGY_HOOK
    save(real, data)
    return "agy: added hook " + AGY_HOOK_NAME


def codex_system(check):
    """Make sure /etc/codex/hooks.json has the deny group; run as root."""
    real, data = load(CODEX_HOOKS)
    groups = data.setdefault("hooks", {}).setdefault("PreToolUse", [])
    if CODEX_GROUP in groups:
        return "codex: in place"
    if check:
        return "codex: MISSING system hook"
    groups[:] = [g for g in groups if g.get("matcher") != CODEX_MATCHER] + [CODEX_GROUP]
    data.setdefault("description", CODEX_DESCRIPTION)
    save(real, data, new_mode=0o644)
    os.chmod(real.parent, 0o755)
    return "codex: added system hook"


def codex(check):
    if os.name == "nt":
        return "codex: skipped on Windows"
    if not ALL and not shutil.which("codex"):
        return "codex: not installed"
    try:
        _, data = load(CODEX_HOOKS)
        if CODEX_GROUP in data.get("hooks", {}).get("PreToolUse", []):
            return "codex: in place"
    except PermissionError:
        pass
    if check:
        return "codex: MISSING system hook"
    if os.geteuid() == 0:
        return codex_system(False)
    import subprocess
    run = subprocess.run(["sudo", "-n", sys.executable, "-I", os.path.abspath(__file__), "--codex-system"],
                         capture_output=True, text=True)
    if run.returncode == 0 and run.stdout.strip():
        return run.stdout.strip().splitlines()[-1]
    return "codex: NEEDS ROOT to write /etc/codex/hooks.json (sudo -n refused)"


def main():
    check = "--check" in sys.argv[1:]
    if "--codex-system" in sys.argv[1:]:
        print(codex_system(False))
        return 0
    status = 0
    for step in (claude, agy, codex):
        try:
            line = step(check)
        except (ValueError, json.JSONDecodeError) as e:
            line, status = f"{step.__name__}: left unchanged, file is invalid ({e})", 2
        if "MISSING" in line or "NEEDS ROOT" in line:
            status = max(status, 1)
        print(line)
    return status


if __name__ == "__main__":
    sys.exit(main())
