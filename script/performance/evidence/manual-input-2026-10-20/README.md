# Manual-input evidence

See [the report](../../MANUAL_INPUT_REPORT.md) and [commands](../../README.md).

- `capture-samples.jsonl`: final ABBA raw PERF rows, 108 real captures; `source`
  identifies one of 12 logs. `final-summary.txt` is derived from these rows.
- `stream-samples.jsonl`, `stream-summary.txt`: a separate 108-capture ABBA with
  actual streaming PCM conversion; includes 108 file/frame integrity rows.
- `final-integrity-samples.jsonl`, `final-integrity-results.json`: eight fresh
  processes, 48 short captures, reuse both off and on; all passed in the final run.
- `failed-lifecycle-175653.log`, `integrity-experiments.json`,
  `integrity-experiment-samples.jsonl`: retained intermittent short-capture failures
  and rejected experiments. Never merge these with formal latency/resource samples.
- `initial-capture-samples.jsonl`, `initial-formal-summary.txt`: separate earlier
  ABBA, not merged into final statistics; includes stop-latency outliers in both variants.
- `resource-and-block-samples.json`: process block medians, current RSS growth
  and short stopped-interval CPU/RSS. RSS is not physical footprint or PCM bytes.
- `other-samples.jsonl`: independent pre-change baseline, candidate pilot,
  hardware lifecycle, and separate leak-check capture runs.
- `baseline-phases-summary.txt`, `candidate-phases-summary.txt`: independent
  Time Profiler intervals. These timings are excluded from formal ABBA.
- `leaks-pool*.txt`: noContent scans, both 3 leaks / 512 bytes; not a zero-leak claim.
- `environment.json`, `binary-and-source-sha256.txt`: input/build conditions
  and exact measurement binary plus relevant production-source identities.
- `final-*-tests.log`, `tsan-tests.log`, `native-*.log`, `package-validation.txt`:
  checks and packaging. Opt-in performance tests run separately from ordinary tests.
- `current-app-idle.json`: current packaged app, before GUI recording; CPU clock
  resolution is 0.01 seconds, RSS is a sequence of samples rather than a peak.
- `checks.json`, `xcode-diagnostics.json`, `package-sha256.txt`: observed statuses,
  final IDE diagnostics and newly generated archive identity.

Raw logs, failed System Trace attempt, successful `.trace` directories, XML,
source archives and binary snapshots remain at:

`/Users/hanjian/Desktop/HoldToTalk/.build/performance/manual-2026-10-20/`

Archive this ignored directory before cleaning `.build`.
