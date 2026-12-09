"""Inspect the sandboxed probe from outside its sandbox. Never stop an existing app."""
from pathlib import Path
import re
import subprocess
import sys
import time

TYPES = {"PreventUserIdleDisplaySleep", "PreventUserIdleSystemSleep", "UserIsActive"}


def sample(pid, active, label):
    output = subprocess.check_output(["/usr/bin/pmset", "-g", "assertions"], text=True, timeout=4)
    lines = [line.strip() for line in output.splitlines() if f"pid {pid}(" in line and "Wattson Coffee:" in line]
    rows = [re.search(r"\[(0x[\da-f]+)\] (\d+):(\d+):(\d+) (\w+) named:", line) for line in lines]
    assert all(rows) and len(rows) == (3 if active else 0), (label, lines)
    ids = {row[5]: row[1] for row in rows}
    assert set(ids) == (TYPES if active else set()), (label, lines)
    if label == "codex":
        print(*lines, sep="\n")
        print("Separate CodexAwake records excluded:", output.count("(CodexAwake):"))
    if label.startswith("heartbeat"):
        age = next(int(r[2]) * 3600 + int(r[3]) * 60 + int(r[4]) for r in rows if r[5] == "UserIsActive")
        assert age < 6, (label, lines)
        print(label, "user activity age", age, "s")
    print(label, len(ids), "assertions")
    return {k: v for k, v in ids.items() if k != "UserIsActive"}


def rss(pid):
    return int(subprocess.check_output(["/bin/ps", "-p", str(pid), "-o", "rss="], timeout=3))


probe, fixture, bundle = sys.argv[1:]
child = None
previous = {}
process = subprocess.Popen([probe, bundle], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
try:
    for line in process.stdout:
        label, status, *details = line.split(maxsplit=2)
        ids = sample(process.pid, status == "on", label)
        if ids and previous:
            assert ids == previous, (label, previous, ids)
        previous = ids
        if label in {"unmatched", "relaunch"}:
            child = subprocess.Popen([fixture, "--fixture"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
        if label in {"beforeQuit", "fixtureOnly"}:
            child.terminate()
            child.wait(timeout=3)
            child = None
        if label == "afterQuit":
            # Retire the first launch before reusing this path. The shared shell
            # cleanup owns the second launch and all interrupted runs.
            registrar = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            subprocess.run([registrar, "-u", Path(fixture).parents[2]], timeout=5, check=True)
        if label == "elapsed":
            print(details[0].strip(), "rssKiB", baseline, "->", rss(process.pid))
        process.stdin.write("ok\n")
        process.stdin.flush()
        if label == "hidden":
            baseline = rss(process.pid)
            for i, seconds in enumerate([12, 9]):
                time.sleep(seconds)
                assert sample(process.pid, True, f"heartbeat{i + 1}") == ids
    assert process.wait(timeout=3) == 0 and label == "beforeExit"
    sample(process.pid, False, "exited")
finally:
    for owned in (child, process):
        if owned and owned.poll() is None:
            owned.kill()
            owned.wait(timeout=3)
