#!/usr/bin/env python3
"""Attach Instruments to an authorized replay process; keep profiling out of AB samples."""
import json
import os
from pathlib import Path
import subprocess
import sys

bundle, prefix, pool = sys.argv[1:4]
backend = sys.argv[4] if len(sys.argv) > 4 else "default"
assert backend in {"default", "explicit"}
template = sys.argv[5] if len(sys.argv) > 5 else "System Trace"
repetitions = 40 if backend == "explicit" else 24
prefix = Path(prefix).resolve()
prefix.parent.mkdir(parents=True, exist_ok=True)
env = {key: value for key, value in os.environ.items()
       if key in {"PATH", "HOME", "USER", "TMPDIR", "DEVELOPER_DIR"}}
env.update(HTT_PERF="capture", HTT_PERF_POOL=pool,
           HTT_PERF_DEFAULT_ONLY="1" if backend == "default" else "0",
           HTT_PERF_EXPLICIT_ONLY="1" if backend == "explicit" else "0",
           HTT_PERF_N=str(repetitions), HTT_PERF_LABEL=f"profile-{backend}-pool{pool}")
if os.environ.get("HTT_PERF_DEVICE_UID"):
    env["HTT_PERF_DEVICE_UID"] = os.environ["HTT_PERF_DEVICE_UID"]
for key in ["HTT_PERF_CAPTURE_STREAM", "HTT_PERF_PROFILE_DELAY_SECONDS"]:
    if os.environ.get(key): env[key] = os.environ[key]
with prefix.with_suffix(".log").open("w") as log, Path(f"{prefix}-xctrace.log").open("w") as trace_log:
    process = subprocess.Popen(
        ["xcrun", "xctest", "-XCTest", "HoldToTalkTests.PerformanceReplayTests/testCaptureStartup", bundle],
        env=env, stdout=log, stderr=subprocess.STDOUT)
    try:
        trace = subprocess.run(
            ["xcrun", "xctrace", "record", "--template", template, "--attach", str(process.pid),
             "--time-limit", "15s", "--output", f"{prefix}.trace"],
            stdout=trace_log, stderr=subprocess.STDOUT, timeout=180)
        status = process.wait(timeout=60)
        if trace.returncode or status:
            raise RuntimeError(f"xctrace={trace.returncode}, replay={status}; see logs")
    finally:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=10)
rows = [json.loads(line[5:]) for line in prefix.with_suffix(".log").read_text().splitlines()
        if line.startswith("PERF ")]
assert sum(r["name"] == "capture" for r in rows) == repetitions, "Replay skipped or incomplete"
print(f"Saved {prefix}.trace; {repetitions} real captures completed")
