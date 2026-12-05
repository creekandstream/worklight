"""Passive hook receiver. Write only the structural fields consumed by Worklight."""
import ctypes
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import time


def ancestry(integration):
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    pid = os.getppid()
    host = owner = None
    names = {"codex": ("codex",), "claude": ("claude",), "grok": ("grok", "grok-macos-x86_64")}
    for _ in range(16):
        path = ctypes.create_string_buffer(4096)
        lib.proc_pidpath(pid, path, len(path))
        for name in ("Claude", "Codex"):
            if ("/" + name + ".app/Contents/").encode() in path.value:
                host = name
        if owner is None and os.fsdecode(path.value).rsplit("/", 1)[-1] in names[integration]:
            info = ctypes.create_string_buffer(256)
            size = lib.proc_pidinfo(pid, 3, 0, info, len(info))
            if size >= 136:
                # proc_bsdinfo ends with the process start timeval, in seconds and microseconds.
                seconds = int.from_bytes(info.raw[size-16:size-8], sys.byteorder)
                micros = int.from_bytes(info.raw[size-8:size], sys.byteorder)
                owner = {"pid": pid, "seconds": seconds, "micros": micros}
        # proc_bsdshortinfo begins with pid and ppid (uint32).
        info = ctypes.create_string_buffer(128)
        if pid <= 1 or lib.proc_pidinfo(pid, 13, 0, info, 64) < 8:
            break
        pid = int.from_bytes(info.raw[4:8], sys.byteorder)
    return host, owner


def main():
    integration, expected, matcher = sys.argv[1:]
    payload = json.load(sys.stdin.buffer)
    if payload.get("hook_event_name") != expected:
        return
    session = payload.get("sessionId" if integration == "grok" else "session_id")
    if not isinstance(session, str) or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_-]{0,127}", session):
        return
    agent = {"codex": "Codex", "claude": "Claude Code", "grok": "Grok Build"}[integration]
    host, owner = ancestry(integration)
    if integration == "claude" and host == "Claude":
        agent = "Claude Mac app"
    event = expected
    if expected == "Notification":
        if matcher != (payload.get("notification_type") or payload.get("notificationType")):
            return
        event = matcher
    project = Path(payload.get("cwd") or "").name[:160]
    stamp = time.time()
    if integration == "grok" and isinstance(payload.get("timestamp"), str):
        # Use the event time so a delayed hook cannot supersede a later log resolution.
        stamp = datetime.datetime.fromisoformat(payload["timestamp"].replace("Z", "+00:00")).timestamp()
    row = {"id": session, "agent": agent, "event": event, "project": project, "at": stamp,
           "desktop": host == "Codex", "owner": owner, "noBackground": payload.get("background_tasks") == []}
    folder = Path.home() / "Library/Caches/Worklight/hooks"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    file = folder / (hashlib.sha256((agent + "/" + session).encode()).hexdigest() + ".json")
    fd = os.open(folder, os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        history = json.loads(file.read_bytes()) if file.exists() else []
        history = [r for r in history[-31:] if r["at"] > stamp - 3600]
        if history and stamp < history[-1]["at"]:
            return
        handle, temp = tempfile.mkstemp(dir=folder, prefix=".event-")
        try:
            with os.fdopen(handle, "w") as out:
                json.dump(history + [row], out)
            os.replace(temp, file)
        finally:
            Path(temp).unlink(missing_ok=True)
        for old in folder.glob("*.json"):
            if re.fullmatch(r"[a-f0-9]{64}\.json", old.name) and old.stat().st_mtime < stamp - 86400:
                old.unlink()
    finally:
        os.close(fd)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except (OSError, TypeError, ValueError, KeyError):
        pass  # Failure to observe must never change an agent's decision.
