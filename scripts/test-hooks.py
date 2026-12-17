"""Exercise installation and the installed command only inside a temporary home."""
import json
import os
from pathlib import Path
import shutil
import shlex
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix="worklight-proof-") as tmp:
    folder = Path(tmp)
    home = folder / "Fixture's home"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), PATH="/usr/bin:/bin")
    app = folder / "Before move.app"
    shutil.copytree(Path(sys.argv[1]).resolve().parents[2], app)
    binary = app / "Contents/MacOS/Worklight"
    helper = home / "Library/Application Support/Worklight/worklight-hook"
    providers = ["codex", "claude", "grok", "antigravity"]
    configs = [home / ".codex/hooks.json", home / ".claude/settings.json", home / ".grok/hooks/worklight.json"]
    antigravity = home / ".gemini/config/hooks.json"
    (home / ".gemini/antigravity-cli").mkdir(parents=True)
    orig = b'{ "keep": true, "hooks": {"Stop": []} }\n'
    user_hooks = {"user-hook": {"enabled": False, "PreInvocation": [{"command": "/usr/bin/true"}]}}
    originals = [orig] * len(configs) + [json.dumps(user_hooks).encode()]
    configs.append(antigravity)
    for path, original in zip(configs, originals):
        path.parent.mkdir(parents=True)
        path.write_bytes(original)

    def run(action, *args):
        return subprocess.check_output([binary, "--hooks", action, *args], env=env, text=True)

    def expect_status(status):
        assert run("status").splitlines() == [f"{provider} {status}" for provider in providers]

    def backups():
        return sorted(home.glob(".*/**/*.worklight-backup-*"))

    expect_status("Not connected")
    for config, provider, original in zip(configs, providers, originals):
        key = "worklight" if provider == "antigravity" else "hooks"
        for malformed in (b'{"hooks":', b'{"hooks": {},}', json.dumps({key: []}).encode()):
            config.write_bytes(malformed)
            for action in ("status", "install", "remove"):
                refused = subprocess.run([binary, "--hooks", action, provider], capture_output=True, env=env)
                assert refused.returncode != 0 and b"Malformed hook configuration" in refused.stderr
                assert config.read_bytes() == malformed
            assert not backups() and not helper.exists()
        config.write_bytes(original)
    print("All four providers refused malformed configs without writes")

    # Exercise the developer entry point for one provider and the app command for the others.
    result = subprocess.check_output([ROOT / "scripts/hooks.sh", "install", "codex"], env=env, text=True)
    assert result.strip() == "codex Connected"
    for provider, path, original in zip(providers[1:], configs[1:], originals[1:]):
        assert path.read_bytes() == original
        assert run("install", provider).strip() == f"{provider} Connected"
    expect_status("Connected")
    assert helper.is_file() and helper.stat().st_mode & 0o777 == 0o700
    assert helper.read_bytes() == (app / "Contents/Helpers/worklight-hook").read_bytes()
    installed = [p.read_bytes() for p in configs]
    agy_settings = json.loads(installed[-1])
    assert agy_settings["user-hook"] == user_hooks["user-hook"]
    hooks = agy_settings["worklight"]
    assert hooks["PreToolUse"][0]["matcher"] == "ask_question"
    assert hooks["PostToolUse"][0]["matcher"] == "*"
    assert set(hooks) == {"PreInvocation", "PreToolUse", "PostToolUse", "Stop"}
    history = backups()
    assert sorted(p.read_bytes() for p in history) == sorted(originals)
    assert all(p.stat().st_mode & 0o777 == 0o600 for p in history)
    run("install")
    assert backups() == history and [p.read_bytes() for p in configs] == installed

    # Use the original install marker format and repo-path commands, including shell quoting.
    legacy_path = folder / "Old checkout's folder/scripts/observe.py"
    legacy_configs = []
    for config in configs[:-1]:
        settings = json.loads(config.read_bytes())
        entries = []
        for event, groups in settings["hooks"].items():
            for group in groups:
                for hook in group["hooks"]:
                    command = shlex.split(hook["command"])
                    if command[0] == str(helper):
                        assert command[1] == "--observe-hook"
                        hook["command"] = shlex.join(["/usr/bin/python3", "-IB", str(legacy_path), *command[2:]])
                        entries.append([event, group])
        marker = config.with_name("." + config.name + ".worklight-install")
        state = json.loads(marker.read_bytes())
        marker.write_text(json.dumps({**state, "entries": entries}))
        config.write_text(json.dumps(settings))
        legacy_configs.append(config.read_bytes())
    assert run("status").splitlines() == [
        *(f"{provider} Connected (legacy)" for provider in providers[:-1]),
        "antigravity Connected",
    ]
    run("install")
    expect_status("Connected")
    assert [p.read_bytes() for p in configs] == installed
    assert sorted(p.read_bytes() for p in set(backups()) - set(history)) == sorted(legacy_configs)
    print("All three repo-path installs detected and migrated with a fresh backup")

    moved_app = folder / "After move.app"
    app.rename(moved_app)
    assert not app.exists()
    binary = moved_app / "Contents/MacOS/Worklight"
    expect_status("Connected")
    owners = {}
    for path, event, matcher, session_key, executable, agent in [
        (configs[0], "PermissionRequest", None, "session_id", "codex", "Codex"),
        (configs[1], "Notification", "permission_prompt", "session_id", "claude", "Claude Code"),
        (configs[2], "Notification", "permission_prompt", "sessionId", "grok-macos-x86_64", "Grok Build"),
    ]:
        groups = json.loads(path.read_bytes())["hooks"][event]
        cmd = next(g for g in groups if g.get("matcher") == matcher)["hooks"][0]["command"]
        envelope = {"hook_event_name": event, session_key: "test", "cwd": "/scratch/repo",
                    "notification_type": matcher, "message": "private-fixture-text"}
        launcher = home / executable
        shutil.copyfile("/bin/bash", launcher)
        launcher.chmod(0o700)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", launcher],
                       check=True, capture_output=True)
        # Keep both shells alive so the observer has to walk past the hook shell.
        with subprocess.Popen([launcher, "-c", '/bin/bash -c "$1"; exit $?', "launcher", cmd + "; exit $?"],
                              env=env, text=True, stdin=subprocess.PIPE) as process:
            process.communicate(json.dumps(envelope))
            assert process.returncode == 0
            owners[agent] = process.pid
    cache = list((home / "Library/Caches/Worklight/hooks").glob("*.json"))
    assert len(cache) == 3 and all("private-fixture-text" not in p.read_text() for p in cache)
    for path in cache:
        row, = json.loads(path.read_bytes())
        owner = row["owner"]
        assert owner["pid"] == owners[row["agent"]] and owner["seconds"] > 0 and 0 <= owner["micros"] < 1_000_000

    # Keep the fake agy alive as an ancestor while its installed hook runs.
    launcher = home / "agy"
    shutil.copyfile("/bin/bash", launcher)
    launcher.chmod(0o700)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", launcher], check=True, capture_output=True)
    scenario = home / "scenario.json"
    subprocess.run(hooks["PreInvocation"][0]["command"], shell=True, check=True, env=env, text=True,
                   input=json.dumps({"hookEventName": "PreInvocation", "conversationId": "noncli"}))
    assert set((home / "Library/Caches/Worklight/hooks").glob("*.json")) == set(cache)
    for event, extra, expected_event, expected in [
        ("PreInvocation", {}, "PreInvocation", "working"),
        ("PreToolUse", {"toolCall": {"name": "run_command"}}, "PreInvocation", "working"),
        ("PreToolUse", {"toolCall": {"name": "ask_question"}}, "AskQuestion", "needs-you"),
        ("PostToolUse", {"toolCall": {"name": "ask_question"}}, "PostToolUse", "working"),
        ("Stop", {"terminationReason": "NO_TOOL_CALL", "fullyIdle": False}, "PostToolUse", "working"),
        ("Stop", {"terminationReason": "NO_TOOL_CALL", "fullyIdle": True}, "Stop", "done"),
        ("PreInvocation", {}, "PreInvocation", "working"),
        ("Stop", {"terminationReason": "USER_CANCELED", "fullyIdle": True}, "TurnCancelled", None),
    ]:
        handler = hooks[event][0]
        if event in {"PreToolUse", "PostToolUse"}:
            handler = handler["hooks"][0]
        cmd = handler["command"]
        envelope = {"hookEventName": event, "conversationId": "test", "cwd": "/scratch/repo",
                    "lastUserInput": "private-fixture-text", "transcriptPath": "/private/fixture.jsonl", **extra}
        with subprocess.Popen([launcher, "-c", '/bin/sh -c "$1"; exit $?', "launcher", cmd + "; exit $?"],
                              env=env, text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
            stdout, _ = process.communicate(json.dumps(envelope))
            assert process.returncode == 0 and stdout == ""
        receipt, = set((home / "Library/Caches/Worklight/hooks").glob("*.json")) - set(cache)
        raw = receipt.read_text()
        assert "private-fixture-text" not in raw and envelope["transcriptPath"] not in raw
        history_rows = json.loads(raw)
        latest = history_rows[-1]
        assert latest["event"] == expected_event
        if expected_event not in {"PreInvocation", "PostToolUse"} or event == expected_event:
            assert latest["owner"]["pid"] == process.pid
        scenario.write_text(json.dumps({"now": latest["at"], "events": [
            {"agent": h["agent"], "stream": h["id"], "at": h["at"], "hook": h} for h in history_rows
        ]}))
        snapshot = json.loads(subprocess.check_output([binary, "--simulate", str(scenario)], env=env))
        rows = [(r["agent"], r["project"], r["state"]) for r in snapshot["rows"]]
        expected_rows = [("Antigravity", "repo", expected)] if expected else []
        assert rows == expected_rows, (event, rows, expected_rows)
    print("Antigravity hooks: Working, Needs you, response, background work, Done and cancellation verified")

    print("All four installed hook commands ran after moving the app")
    history = backups()
    run("remove")
    assert [p.read_bytes() for p in configs] == originals
    assert sorted(p.read_bytes() for p in set(backups()) - set(history)) == sorted(installed)
    history = backups()
    run("remove")
    assert backups() == history
    expect_status("Not connected")
    for path in configs:
        path.unlink()
    run("install")
    edited = json.loads(configs[1].read_bytes())
    edited["additionalSetting"] = 1
    configs[1].write_text(json.dumps(edited))
    edited = json.loads(antigravity.read_bytes())
    edited.update(user_hooks)
    antigravity.write_text(json.dumps(edited))
    run("remove")
    assert not configs[0].exists() and not configs[2].exists()
    assert json.loads(configs[1].read_bytes()) == {"additionalSetting": 1}
    assert json.loads(antigravity.read_bytes()) == user_hooks
    print("Temporary HOME: backups, idempotence, sanitized receipts, agent ancestry, exact restoration and intervening edits verified")

    # A copied legacy configuration may arrive without its original install marker.
    legacy_settings = json.loads(legacy_configs[0])
    configs[0].write_text(json.dumps(legacy_settings))
    assert run("status", "codex").strip() == "codex Connected (legacy)"
    run("install", "codex")
    run("remove", "codex")
    assert json.loads(configs[0].read_bytes()) == json.loads(orig)
    print("Legacy hooks without a marker can also be migrated and removed")
