"""Sample the headless app and assert that its monitor runs without a status item."""
import ctypes
import errno
import os
import subprocess
import sys
import tempfile
import time

libproc = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)


class Usage(ctypes.Structure):
    # Layout of macOS rusage_info_v0.
    _fields_ = [
        ("uuid", ctypes.c_uint8 * 16),
        ("user_time", ctypes.c_uint64),
        ("system_time", ctypes.c_uint64),
        ("wakeups_and_memory", ctypes.c_uint64 * 4),
        ("resident_size", ctypes.c_uint64),
        ("footprint", ctypes.c_uint64),
        ("start", ctypes.c_uint64),
        ("exit", ctypes.c_uint64),
    ]


def descendants(pid):
    capacity = 16
    while True:
        pids = (ctypes.c_int * capacity)()
        count = libproc.proc_listchildpids(pid, pids, ctypes.sizeof(pids))
        if count < capacity:
            return pids[:max(count, 0)]
        capacity *= 2


with tempfile.TemporaryDirectory() as fixture, tempfile.TemporaryFile() as log:
    start = time.monotonic()
    app = subprocess.Popen([sys.argv[1], "--headless-idle"], stderr=log,
                           env={**os.environ, "WORKLIGHT_DEBUG": "1", "TMPDIR": fixture})
    try:
        cpu_times = {}
        peak = 0
        for sample in range(1, 13):
            time.sleep(max(0, start + sample * 5 - time.monotonic()))
            if app.poll() is not None:
                sys.exit(f"Worklight exited before sample {sample} (status {app.returncode})")
            rss = 0
            pending = [app.pid]
            while pending:
                pid = pending.pop()
                usage = Usage()
                if libproc.proc_pid_rusage(pid, 0, ctypes.byref(usage)) != 0:
                    error = ctypes.get_errno()
                    if pid != app.pid and error == errno.ESRCH:
                        continue
                    sys.exit(f"Could not sample Worklight process {pid}: {os.strerror(error)}")
                cpu_times[pid, usage.start] = usage.user_time + usage.system_time
                rss += usage.resident_size
                pending.extend(descendants(pid))
            peak = max(peak, rss)
        mean = sum(cpu_times.values()) / 1e9 / (time.monotonic() - start) * 100
        print(f"Idle CPU mean {mean:.2f}% over 60 s (12 samples, descendants included), peak RSS {peak/1024**2:.1f} MiB")
    finally:
        if app.poll() is None:
            app.terminate()
            app.wait(timeout=5)
    log.seek(0)
    messages = log.read().splitlines()

if b"Worklight status: created status item" in messages:
    sys.exit("Headless idle created a status item")
if b"Worklight status: headless monitor read completed" not in messages:
    sys.exit("Headless idle did not complete a monitor read")
print("Headless monitor read completed with no status item")
sys.exit(0 if mean < 2 else 1)
