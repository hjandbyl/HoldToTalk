#!/usr/bin/env python3
"""Summarize raw PERF rows without silently including profiler or pilot runs."""
import json
import statistics
import sys
from pathlib import Path

root = Path(sys.argv[1])
groups = {0: [], 1: []}
raw = []
for path in sorted(root.glob("r*-pool*.log")):
    rows = [json.loads(line[5:]) for line in path.read_text().splitlines() if line.startswith("PERF ")]
    variant = int(path.stem[-1])
    for row in rows:
        row["source"] = path.name
        raw.append(row)
        if row["name"] == "capture":
            groups[variant].append(row)
    before = next(x for x in rows if x["name"] == "captureBatchStopped")
    after = next(x for x in rows if x["name"] == "captureIdleAfter")
    print(path.name, "idle CPU %",
          round((after["cpuMs"] - before["cpuMs"]) / ((after["uptime"] - before["uptime"]) * 10), 3),
          "resident MiB", round(after["residentBytes"] / 2**20, 2))

for variant, rows in groups.items():
    for condition, subset in [("first in process", [r for r in rows if r["index"] == 0]),
                              ("warm", [r for r in rows if r["index"] > 0])]:
        for key in ["startMs", "firstFrameMs", "stopMs"]:
            values = [r[key] for r in subset]
            print(variant, condition, key, "n", len(values),
                  "median/min/max", *(round(v, 3) for v in [statistics.median(values), min(values), max(values)]))
    print(variant, "max process RSS MiB", round(max(r["processPeakRSSBytes"] for r in rows) / 2**20, 2))
baseline = statistics.median(r["firstFrameMs"] for r in groups[0] if r["index"] > 0)
candidate = statistics.median(r["firstFrameMs"] for r in groups[1] if r["index"] > 0)
print("Warm first frame savings ms/%", baseline - candidate, (baseline - candidate) / baseline * 100)
(root / "samples.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False, sort_keys=True) + "\n" for r in raw))
