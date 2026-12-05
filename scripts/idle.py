"""Sample the app and its entire process tree with the menu closed."""
import os
import subprocess
import sys
import time

try:
    subprocess.run(["/bin/ps", "-o", "%cpu=", "-p", str(os.getpid())],
                   stdout=subprocess.DEVNULL, check=True)
except (OSError, subprocess.CalledProcessError) as error:
    print(f"ps sampling preflight failed: {error}", flush=True)

app = subprocess.Popen([sys.argv[1], "--demo-idle"])
try:
    samples = []
    peak = 0
    start = time.monotonic()
    for sample in range(1, 13):
        time.sleep(max(0, start + sample * 5 - time.monotonic()))
        if app.poll() is not None:
            sys.exit(f"Worklight exited before sample {sample} (status {app.returncode})")
        lines = subprocess.check_output(["/bin/ps", "-axo", "pid=,ppid=,%cpu=,rss="], text=True)
        processes = [line.split() for line in lines.splitlines()]
        tree = {str(app.pid)}
        while True:
            children = {pid for pid, parent, _, _ in processes if parent in tree}
            if children <= tree:
                break
            tree |= children
        selected = [row for row in processes if row[0] in tree]
        if not selected:
            sys.exit("No sample for the Worklight process")
        samples.append(sum(float(row[2]) for row in selected))
        peak = max(peak, sum(int(row[3]) for row in selected))
    mean = sum(samples) / len(samples)
    print(f"Idle CPU mean {mean:.2f}% over 60 s (12 samples, descendants included), peak RSS {peak/1024:.1f} MiB")
    sys.exit(0 if mean < 2 else 1)
finally:
    if app.poll() is None:
        app.terminate()
        app.wait(timeout=5)
