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
    providers = ["codex", "claude", "grok", "gemini"]
    configs = [home / ".codex/hooks.json", home / ".claude/settings.json", home / ".grok/hooks/worklight.json"]
    gemini = home / ".gemini/settings.json"
    orig = b'{ "keep": true, "hooks": {"Stop": []} }\n'
    gemini_original = {"general": {"previewFeatures": True}, "hooksConfig": {"enabled": True},
                       "hooks": {"BeforeAgent": [{"hooks": [{"type": "command", "command": "/usr/bin/true"}]}]}}
    originals = [orig] * len(configs) + [json.dumps(gemini_original).encode()]
    configs.append(gemini)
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
        for malformed in (b'{"hooks":', b'{"hooks": {},}', b'{"hooks": []}'):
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
    gemini_settings = json.loads(installed[-1])
    for key in ("general", "hooksConfig"):
        assert gemini_settings[key] == gemini_original[key]
    assert gemini_settings["hooks"]["BeforeAgent"][0] == gemini_original["hooks"]["BeforeAgent"][0]
    history = backups()
    assert sorted(p.read_bytes() for p in history) == sorted(originals)
    assert all(p.stat().st_mode & 0o777 == 0o600 for p in history)
    run("install")
    assert backups() == history and [p.read_bytes() for p in configs] == installed

    # Use the original install marker format and repo-path commands, including shell quoting.
    legacy_path = folder / "Old checkout's folder/scripts/observe.py"
    legacy_configs = []
    for config in configs:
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
    expect_status("Connected (legacy)")
    run("install")
    expect_status("Connected")
    assert [p.read_bytes() for p in configs] == installed
    assert sorted(p.read_bytes() for p in set(backups()) - set(history)) == sorted(legacy_configs)
    print("All four repo-path installs detected and migrated with a fresh backup")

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

    # Gemini is a Node CLI. Exercise the installed commands under a fake Node ancestor.
    launcher = home / "node"
    shutil.copyfile("/bin/bash", launcher)
    launcher.chmod(0o700)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", launcher], check=True, capture_output=True)
    transcript = home / ".gemini/tmp/repo/chats/session-fixture.jsonl"
    transcript.parent.mkdir(parents=True)
    transcript.write_text('{"sessionId":"test","projectHash":"fixture"}\n'
                          '{"id":"reply","type":"gemini","content":"private-fixture-text","tokens":{"total":1234}}\n')
    scenario = home / "scenario.json"
    for event, notification, expected in [
        ("SessionStart", None, None),
        ("BeforeAgent", None, "working"),
        ("Notification", "OtherNotification", "working"),
        ("Notification", "ToolPermission", "needs-you"),
        ("AfterTool", None, "working"),
        ("Notification", "ToolPermission", "needs-you"),
        ("BeforeModel", None, "working"),
        ("AfterAgent", None, "done"),
        ("BeforeAgent", None, "working"),
        ("AfterAgent", None, None),
        ("SessionEnd", None, None),
    ]:
        group = gemini_settings["hooks"][event][-1]
        if event == "Notification":
            assert group["matcher"] == "ToolPermission"
        cmd = group["hooks"][0]["command"]
        envelope = {"hook_event_name": event, "session_id": "test", "cwd": "/scratch/repo",
                    "notification_type": notification, "prompt": "private-fixture-text",
                    "prompt_response": "private-fixture-text", "transcript_path": str(transcript)}
        no_response = event == "AfterAgent" and expected is None
        if no_response:
            envelope["prompt_response"] = "[no response text]"
        with subprocess.Popen([launcher, "-c", '/bin/bash -c "$1"; exit $?', "launcher", cmd + "; exit $?"],
                              env=env, text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
            stdout, _ = process.communicate(json.dumps(envelope))
            assert process.returncode == 0 and stdout == ""
        receipt, = set((home / "Library/Caches/Worklight/hooks").glob("*.json")) - set(cache)
        raw = receipt.read_text()
        assert "private-fixture-text" not in raw and str(transcript) not in raw
        history_rows = json.loads(raw)
        latest = history_rows[-1]
        if notification == "OtherNotification":
            assert latest["event"] == "BeforeAgent"
        else:
            expected_event = "NoResponse" if no_response else (notification or event)
            assert latest["owner"]["pid"] == process.pid and latest["event"] == expected_event
        if event == "AfterAgent" and not no_response:
            assert latest["totalTokens"] == 1234
        elif no_response:
            assert "totalTokens" not in latest
        scenario.write_text(json.dumps({"now": latest["at"], "events": [
            {"agent": h["agent"], "stream": h["id"], "at": h["at"], "hook": h} for h in history_rows
        ]}))
        snapshot = json.loads(subprocess.check_output([binary, "--simulate", str(scenario)], env=env))
        rows = [(r["agent"], r["project"], r["state"]) for r in snapshot["rows"]]
        expected_rows = [("Gemini CLI", "repo", expected)] if expected else []
        assert rows == expected_rows, (event, notification, rows, expected_rows)
    print("Gemini hooks: Working, Needs you, resolution, Done, SessionEnd, and local token count verified")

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
    edited = json.loads(gemini.read_bytes())
    edited["hooks"]["BeforeAgent"].extend(gemini_original["hooks"]["BeforeAgent"])
    edited["general"] = {"previewFeatures": False}
    edited["hooksConfig"] = gemini_original["hooksConfig"]
    gemini.write_text(json.dumps(edited))
    run("remove")
    assert not configs[0].exists() and not configs[2].exists()
    assert json.loads(configs[1].read_bytes()) == {"additionalSetting": 1}
    assert json.loads(gemini.read_bytes()) == {**gemini_original, "general": {"previewFeatures": False},
                                             "hooks": {"BeforeAgent": gemini_original["hooks"]["BeforeAgent"]}}
    print("Temporary HOME: backups, idempotence, sanitized receipts, agent ancestry, exact restoration and intervening edits verified")

    # A copied legacy configuration may arrive without its original install marker.
    legacy_settings = json.loads(legacy_configs[0])
    configs[0].write_text(json.dumps(legacy_settings))
    assert run("status", "codex").strip() == "codex Connected (legacy)"
    run("install", "codex")
    run("remove", "codex")
    assert json.loads(configs[0].read_bytes()) == json.loads(orig)
    print("Legacy hooks without a marker can also be migrated and removed")
