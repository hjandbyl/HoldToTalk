#!/usr/bin/env python3
"""Fresh-process ABBA hardware lifecycle checks; preserve failures and raw rows."""
import json
import os
from pathlib import Path
import subprocess
import sys

bundle = str(Path(sys.argv[1]).resolve())
root = Path(sys.argv[2]).resolve()
root.mkdir(parents=True, exist_ok=True)
base = {k: v for k, v in os.environ.items()
        if k in {"PATH", "HOME", "USER", "TMPDIR", "DEVELOPER_DIR"}}
results, samples = [], []
for index, pool in enumerate([0, 1, 1, 0] * 2):
    env = base.copy()
    env.update(HTT_PERF="explicit-lifecycle", HTT_PERF_POOL=str(pool),
               HTT_PERF_LABEL=f"integrity-{index}-pool{pool}")
    for key in ["HTT_PERF_DEVICE_UID", "HTT_PERF_HOLD_SECONDS"]:
        if os.environ.get(key): env[key] = os.environ[key]
    path = root / f"integrity-{index}-pool{pool}.log"
    with path.open("w") as log:
        run = subprocess.run(["xcrun", "xctest", "-XCTest",
                              "HoldToTalkTests.PerformanceReplayTests/testExplicitCaptureLifecycle", bundle],
                             env=env, stdout=log, stderr=subprocess.STDOUT, timeout=45)
    rows = [json.loads(line[5:]) for line in path.read_text().splitlines() if line.startswith("PERF ")]
    for row in rows:
        row["source"] = path.name
        samples.append(row)
    captures = [r for r in rows if r["name"] == "explicitLifecycle"]
    passed = run.returncode == 0 and len(captures) == 6
    results.append(dict(pool=pool, passed=passed, exitCode=run.returncode, log=path.name))
    print(path.name, "PASS" if passed else "FAIL", flush=True)
(root / "results.json").write_text(json.dumps(results, indent=2) + "\n")
(root / "samples.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False, sort_keys=True) + "\n" for r in samples))
sys.exit(0 if all(r["passed"] for r in results) else 1)
