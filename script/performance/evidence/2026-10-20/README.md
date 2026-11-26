# Evidence index

See [the report](../../REPORT.md) for conclusions and
[reproduction commands](../../README.md). All times in sample rows are
milliseconds unless named `uptime` (seconds) or `_ns` (nanoseconds).

- `environment.json`: fixed hardware, software, device and build conditions.
- `capture-samples.jsonl`: every PERF row from the completed three ABBA blocks;
  108 captures, including 12 process-first captures. `source` identifies the
  original log. `formal-summary.txt` is derived from these samples.
- `other-samples.jsonl`: public-fixture local/cloud replay, coordinator replay,
  target AX readback, reverted tap experiment and separate leak-check runs.
  `source` distinguishes these experiments. Do not pool them into the formal AB.
- `trace-phase-samples.json`, `configure-thread-states.json`: exported phase
  durations and baseline configuration thread-state totals. Full XML and trace
  bundles remain in the local evidence root below.
- `initial-idle-ps.json`: exploratory existing-app idle measurements.
- `local-trace-summary.txt`: separate profiled local replay; not formal AB timing.
- `leaks-clean-pool*.txt`: scans with allocation contents disabled; both report
  4 leaks / 592 bytes. This is not a claim that either process is leak-free.
- `fixture-sha256.txt`, `replay-binary-sha256.txt`: measured inputs and optimized
  binary snapshot identity.
- `baseline-tests.log`, `final-*-tests.log`, `native-*.log`: canonical CLI checks.
  Native build/launch uses the repository's default Debug configuration; all
  formal performance comparisons use SwiftPM Release.
- `checks.json`, `xcode-diagnostics.json`, `reproduction-script.log`: observed
  command statuses, IDE diagnostics and successful trace-script reproduction.

Raw logs, exported XML, `.trace` directories, and exact binary snapshots:

`/Users/hanjian/Desktop/HoldToTalk/.build/performance/2026-10-20/`

This directory is ignored by Git. Archive it before cleaning `.build`.
Instruments-launch attempts that skipped microphone capture and the interrupted
`formal/` pilot are retained there but excluded from the reported comparison.
