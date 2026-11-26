#!/usr/bin/env bash
set -euo pipefail
# Build once with ./script/test.sh -c release; copy the Release products before editing.
# Both variants execute the SAME optimized code. Only the stopped-engine pool is toggled.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
BUNDLE="${1:?Usage: compare_capture.sh /absolute/path/HoldToTalkTests.xctest output-directory}"
OUTPUT="${2:?Provide an output directory}"
BACKEND="${3:-default}"
case "$BACKEND" in
  default) DEFAULT_ONLY=1; EXPLICIT_ONLY=0 ;;
  explicit) DEFAULT_ONLY=0; EXPLICIT_ONLY=1 ;;
  *) echo 'Backend must be default or explicit' >&2; exit 2 ;;
esac
mkdir -p "$OUTPUT"
for round in 1 2 3; do
  index=0
  for pool in 0 1 1 0; do
    index=$((index + 1))
    label="r${round}-${index}-pool${pool}"
    HTT_PERF=capture HTT_PERF_DEFAULT_ONLY="$DEFAULT_ONLY" \
      HTT_PERF_EXPLICIT_ONLY="$EXPLICIT_ONLY" HTT_PERF_POOL="$pool" \
      HTT_PERF_N=9 HTT_PERF_LABEL="$label" \
      xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testCaptureStartup \
      "$BUNDLE" > "$OUTPUT/$label.log" 2>&1
    # Do not accept skipped or failed measurement runs as valid samples.
    python3 - "$OUTPUT/$label.log" <<'PY'
import json, sys
rows = [json.loads(line[5:]) for line in open(sys.argv[1]) if line.startswith("PERF ")]
assert sum(row["name"] == "capture" for row in rows) == 9, sys.argv[1]
print(sys.argv[1], "9 samples")
PY
  done
done
