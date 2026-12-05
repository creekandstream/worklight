"""Exercise installation and the installed command only inside a temporary home."""
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix="worklight-proof-") as tmp:
    home = Path(tmp)
    env = dict(os.environ, HOME=tmp)
    configs = [home / ".codex/hooks.json", home / ".claude/settings.json", home / ".grok/hooks/worklight.json"]
    orig = b'{ "keep": true, "hooks": {"Stop": []} }\n'
    for path in configs:
        path.parent.mkdir(parents=True)
        path.write_bytes(orig)

    def run(action):
        return subprocess.check_output([str(ROOT / "scripts/hooks.sh"), action], env=env, text=True)

    def backups():
        return sorted(home.glob(".*/**/*.worklight-backup-*"))

    assert run("status").count("absent") == 3
    print(run("install"), end="")
    assert run("status").count("installed") == 3
    installed = [p.read_bytes() for p in configs]
    history = backups()
    assert len(history) == 3 and all(p.read_bytes() == orig and p.stat().st_mode & 0o777 == 0o600 for p in history)
    assert run("install").count("already installed") == 3
    assert backups() == history and [p.read_bytes() for p in configs] == installed
    for path, event, matcher, session_key in [(configs[0], "PermissionRequest", None, "session_id"),
            (configs[1], "Notification", "permission_prompt", "session_id"),
            (configs[2], "Notification", "permission_prompt", "sessionId")]:
        groups = json.loads(path.read_bytes())["hooks"][event]
        cmd = next(g for g in groups if g.get("matcher") == matcher)["hooks"][0]["command"]
        envelope = {"hook_event_name": event, session_key: "test", "cwd": "/scratch/repo",
                    "notification_type": matcher, "message": "private-fixture-text"}
        subprocess.run(shlex.split(cmd), input=json.dumps(envelope), env=env, text=True, check=True)
    cache = list((home / "Library/Caches/Worklight/hooks").glob("*.json"))
    assert len(cache) == 3 and all("private-fixture-text" not in p.read_text() for p in cache)
    print(run("remove"), end="")
    assert [p.read_bytes() for p in configs] == [orig] * 3
    assert run("status").count("absent") == 3
    for path in configs:
        path.unlink()
    run("install")
    edited = json.loads(configs[1].read_bytes())
    edited["additionalSetting"] = 1
    configs[1].write_text(json.dumps(edited))
    run("remove")
    assert not configs[0].exists() and not configs[2].exists()
    assert json.loads(configs[1].read_bytes()) == {"additionalSetting": 1}
    print("Temporary HOME: backups, idempotence, sanitized receipts, exact restoration and intervening edits verified")
