"""Install Worklight's passive hook groups alongside existing user settings."""
import datetime
import fcntl
import json
import os
from pathlib import Path
import shlex
import sys
import tempfile

HOME_DIR = Path.home()
OBSERVER = Path(__file__).resolve().with_name("observe.py")
INTEGRATIONS = {
    "codex": (".codex/hooks.json", ("UserPromptSubmit", "PermissionRequest", "PostToolUse", "Interrupt", "SessionEnd")),
    "claude": (".claude/settings.json", ("UserPromptSubmit", "PreToolUse", "PostToolUse",
               "PostToolUseFailure", "PermissionDenied", "Notification:permission_prompt",
               "Notification:idle_prompt", "Stop", "StopFailure", "SessionEnd")),
    "grok": (".grok/hooks/worklight.json", ("UserPromptSubmit", "Notification:permission_prompt")),
    "gemini": (".gemini/settings.json", ("SessionStart", "BeforeAgent", "BeforeModel",
               "AfterTool", "Notification:ToolPermission", "AfterAgent", "SessionEnd")),
}


def groups(agent):
    for item in INTEGRATIONS[agent][1]:
        event, _, matcher = item.partition(":")
        command = shlex.join(["/usr/bin/python3", "-IB", str(OBSERVER), agent, event, matcher or "-"])
        group = {"hooks": [{"type": "command", "command": command}]}
        if matcher:
            group["matcher"] = matcher
        yield event, group


def encode(obj):
    return (json.dumps(obj, ensure_ascii=False, indent=2) + "\n").encode()


def write(path, data, mode=0o600):
    fd, name = tempfile.mkstemp(dir=path.parent, prefix=".worklight-")
    try:
        with os.fdopen(fd, "wb") as f:
            os.fchmod(f.fileno(), mode)
            f.write(data)
        os.replace(name, path)
    finally:
        Path(name).unlink(missing_ok=True)



def change(path, agent, action):
    marker = path.with_name("." + path.name + ".worklight-install")
    if path.is_symlink() or marker.is_symlink():
        raise ValueError("symlinked config")
    original = path.read_bytes() if path.exists() else None
    config = json.loads(original) if original is not None else {}
    if not isinstance(config, dict) or not isinstance(config.get("hooks", {}), dict):
        raise ValueError("unexpected hook config")
    hooks = config.get("hooks", {})
    entries = list(groups(agent))
    for event, _ in entries:
        if not isinstance(hooks.get(event, []), list):
            raise ValueError("unexpected hook groups")
    installed = all(group in hooks.get(event, []) for event, group in entries)
    state = json.loads(marker.read_bytes()) if marker.exists() else None
    if action == "status":
        print(agent, "installed" if installed else "partial" if state else "absent")
        return
    if action == "install":
        if installed and state:
            print(agent, "already installed")
            return
        if state is None:
            backup = None
            if original is not None:
                stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
                backup = path.name + ".worklight-backup-" + stamp
                write(path.with_name(backup), original)
            state = {"backup": backup, "mode": path.stat().st_mode & 0o777 if path.exists() else 0o600,
                     "entries": [[event, group] for event, group in entries if group not in hooks.get(event, [])]}
        config["hooks"] = hooks
        for event, group in entries:
            if group not in hooks.setdefault(event, []):
                hooks[event].append(group)
        out = encode(config)
        # Persist rollback information before replacing the config, including on retries.
        write(marker, encode(state))
        write(path, out, state["mode"])
        print(agent, "installed", "backup " + state["backup"] if state["backup"] else "(new config)")
        return
    if not state:
        print(agent, "absent")
        return
    backup = path.with_name(state["backup"]).read_bytes() if state["backup"] else None
    prior = json.loads(backup) if backup is not None else {}
    if original is not None:
        for event, group in state["entries"]:
            values = hooks.get(event, [])
            if group in values:
                values.remove(group)
            if not values and event not in prior.get("hooks", {}):
                hooks.pop(event, None)
        if not hooks and "hooks" not in prior:
            config.pop("hooks", None)
        if config == prior:
            if backup is None:
                path.unlink()
            else:
                write(path, backup, state["mode"])
        else:
            write(path, encode(config), path.stat().st_mode & 0o777)
    marker.unlink()
    print(agent, "removed")


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("install", "remove", "status"):
        sys.exit("Usage: scripts/hooks.sh install|remove|status")
    action = sys.argv[1]
    for agent, (relative, _) in INTEGRATIONS.items():
        path = HOME_DIR / relative
        if not path.parent.exists() and action != "install":
            print(agent, "absent")
            continue
        if action == "install":
            path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(path.parent, os.O_RDONLY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            change(path, agent, action)
        finally:
            os.close(fd)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError):
        sys.exit("Worklight could not safely update or inspect the hook configuration.")
