#!/usr/bin/env python3
"""Parse xctrace os-signpost XML, resolving references and deduplicating schema copies."""
import collections
import json
import statistics
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

path = Path(sys.argv[1])
tree = ET.parse(path)
ids = {e.get("id"): e for e in tree.iter() if e.get("id")}
def dereference(element):
    return ids.get(element.get("ref"), element)

starts, seen, samples = {}, set(), []
for row in tree.findall(".//row"):
    values = [dereference(e) for e in row]
    if len(values) < 10 or values[9].text != "com.local.HoldToTalk":
        continue
    time, kind, sid, name = int(values[0].text), values[3].text, values[5].text, values[6].text
    key = time, kind, sid, name
    if key in seen:
        continue
    seen.add(key)
    if kind == "Begin":
        starts[sid, name] = time
    elif kind == "End" and (sid, name) in starts:
        samples.append(dict(phase=name, end_ns=time, ms=(time - starts.pop((sid, name))) / 1e6))
groups = collections.defaultdict(list)
for sample in samples:
    groups[sample["phase"]].append(sample["ms"])
for name, values in sorted(groups.items()):
    print(name, "n/median/min/max", len(values),
          *(round(v, 3) for v in [statistics.median(values), min(values), max(values)]))
path.with_suffix(".phases.json").write_text(json.dumps(samples, indent=2))
