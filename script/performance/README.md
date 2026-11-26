# HoldToTalk performance replay

These opt-in XCTest entry points use the production services in an optimized
SwiftPM **Release** binary. Ordinary `./script/test.sh` skips them and remains
microphone/network-free. Run measurements serially, with no concurrent builds or
profilers. Keep the machine, microphone, mic mode, model, audio and power settings
fixed. Do not compare native Debug with SwiftPM Release.

## Prepare

```bash
mkdir -p models .build/performance
curl -fL \
  https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17.tar.bz2 \
  -o .build/performance/sensevoice.tar.bz2
tar -xjf .build/performance/sensevoice.tar.bz2 -C models
./script/test.sh -c release
PERF_BIN="$(swift build -c release --show-bin-path --disable-sandbox --cache-path .build/cache/swiftpm --manifest-cache local)"
ditto "$PERF_BIN" .build/performance/release-snapshot
export HTT_PERF_WAV="$PWD/models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17/test_wavs/zh.wav"
PERF_BUNDLE="$PWD/.build/performance/release-snapshot/HoldToTalkTests.xctest"
```

The fixtures are from the [sherpa-onnx model release](https://k2-fsa.github.io/sherpa/onnx/sense-voice/pretrained.html).
Record SHA-256 hashes; downloading a different model invalidates comparisons.
Keep binaries, model payloads, recordings and `.trace` files in ignored storage.
Do not commit credentials or private captured speech.

## Run

```bash
# Real current default microphone: 3 ABBA blocks, 9 captures per process.
# 0 reconstructs AVAudioEngine each time (baseline); 1 reuses one stopped engine.
# Same binary/PCM path/instrumentation; only pool injection changes.
script/performance/compare_capture.sh "$PERF_BUNDLE" .build/performance/ab
python3 script/performance/summarize.py .build/performance/ab

# Manually selected microphone path: HAL AudioUnit (same physical default device
# selected explicitly). Optionally export HTT_PERF_DEVICE_UID for another device;
# an unavailable requested UID fails the replay instead of changing devices.
script/performance/compare_capture.sh "$PERF_BUNDLE" .build/performance/manual-ab explicit
python3 script/performance/summarize.py .build/performance/manual-ab

# Hardware lifecycle: reuse, switch to built-in input and back, retire an active
# lease, reject an unavailable device, verify file/stream frames and release.
HTT_PERF=explicit-lifecycle \
  xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testExplicitCaptureLifecycle "$PERF_BUNDLE"
python3 script/performance/replay_integrity.py "$PERF_BUNDLE" .build/performance/manual-integrity

# Include the real 16 kHz streaming conversion, with file/frame integrity checks;
# the data sink counts bytes and does not contact a cloud provider.
HTT_PERF_CAPTURE_STREAM=1 script/performance/compare_capture.sh "$PERF_BUNDLE" .build/performance/manual-stream-ab explicit

# File -> actual local recognizer; separate preload, first decode, warm decodes.
HTT_PERF=local HTT_PERF_N=20 HTT_PERF_LABEL=local \
  xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testLocalReplay "$PERF_BUNDLE"

# Fixed-file capture replacement -> real coordinator/recognizer -> fake insertion.
# Pairs overlap; metrics include ordered waiting. This is not microphone latency.
HTT_PERF=coordinator HTT_PERF_N=6 \
  xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testCoordinatorReplay "$PERF_BUNDLE"

# Real Volcengine network request, using configured Keychain credential.
# No prompt, no credential printing. Sends the public fixture, paced at 100 ms.
HTT_PERF=cloud HTT_PERF_N=3 \
  xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testCloudReplay "$PERF_BUNDLE"
```

`HTT_PERF_EXPECTED` optionally asserts an exact local transcript (including ITN).
Do not confuse matching the baseline output with perfect recognition accuracy.
Record reference-transcript errors separately.

For target observation, open a new empty TextEdit document whose title contains
`HoldToTalk-Performance`. Keep that document focused. Then:

```bash
HTT_PERF=target HTT_PERF_TARGET_PID="$(pgrep -x TextEdit)" \
  xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testTargetReplay "$PERF_BUNDLE"
```

This inserts only into the dedicated document and polls its AX value every 2 ms.
It measures file-ready -> recognized result -> insertion -> target AX content.
Polling begins after `insert` returns, so this is an upper bound on AX availability;
the polling interval is nominal and includes task scheduling delay.
It does **not** measure physical shortcut delivery, screen rasterization or a
hardware audio path. Close the test document without saving when done.

## Profile separately

```bash
python3 script/performance/profile_capture.py "$PERF_BUNDLE" .build/performance/capture 1
xcrun xctrace export --input .build/performance/capture.trace --toc \
  --output .build/performance/capture-toc.xml
xcrun xctrace export --input .build/performance/capture.trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost"]' \
  --output .build/performance/capture-signposts.xml
python3 script/performance/trace_phases.py .build/performance/capture-signposts.xml

# Explicit-device capture, 40 recordings to keep the target alive during attach.
# The template is an optional fifth argument; use Time Profiler if System Trace
# cannot start in the current environment. Run pool=0 and pool=1 separately.
python3 script/performance/profile_capture.py "$PERF_BUNDLE" .build/performance/manual-profile 1 explicit 'Time Profiler'
```

Attach to the normal authorized test process. Launching it through Instruments can
change its TCC responsibility chain and skip microphone tests; such traces do not
prove capture behavior. Check for real `capture` rows, not just a successful trace.

For a separate leak check, run each pool variant with a longer stopped interval:

```bash
HTT_PERF=capture HTT_PERF_DEFAULT_ONLY=1 HTT_PERF_POOL=0 \
  HTT_PERF_N=30 HTT_PERF_IDLE_SECONDS=30 \
  xcrun xctest -XCTest HoldToTalkTests.PerformanceReplayTests/testCaptureStartup "$PERF_BUNDLE"
# In another terminal, after the captureBatchStopped row, use its pid:
leaks --noContent <pid>
# Repeat with HTT_PERF_POOL=1. The recorded run used a 12-second stopped interval.
```

The scan should occur during the stopped interval, before `capturePoolCleared`.
`--noContent` avoids dumping unrelated process memory strings.

Time Profiler and System Trace perturb execution: use traces to locate phases,
not as the formal latency samples. `PERF` JSON contains cumulative process CPU,
current RSS at boundaries and `getrusage` process-lifetime peak RSS (macOS bytes).
RSS is not physical footprint, retained bytes or the cloud audio queue peak.
Compare per-phase CPU deltas. A short stable RSS sequence is not proof of no leaks.

Signposts use `com.local.HoldToTalk`, `PointsOfInterest`:

| Boundary | Meaning |
|---|---|
| `ShortcutTransition` | Monitor delivery of a matching transition; `eventUptime` is `NSEvent.timestamp`, or -1 for reconciliation |
| `CoordinatorPress/Release` | Coordinator method entry, after app validation/task dispatch |
| `SessionBegin` | Session creation; ID joins per-session events |
| `FirstCapturedFrame` | First nonempty PCM copied into ring; not audio written/transcribed |
| `TailWaitBegin` -> `CaptureStopBegin` | Configured tail plus scheduler delay; Bluetooth tail remains 350 ms |
| `CaptureStopBegin/End` | Backend stopped, ring drained, file closed |
| `CaptureConfigure` | Graph/device/tap preparation |
| `CaptureHardwareStart` | Backend start call (first callback can arrive later) |
| `LocalQueueWait` | Submitted work -> serial recognition worker entry |
| `LocalModelLoad`, `LocalDecode`, `LocalTranscribe` | Model initialization, decoder C call, whole file transcription |
| `CloudFinalSendReturned` -> `CloudFinalResponse` | Client observations; mixes transport and remote wait, no server attribution |
| `CoordinatorResult` -> `InsertionBegin` | Ordered insertion queue/scheduling delay |
| `AXWriteReturned`, `UnicodeEventsPosted`, `PasteEventsPosted` | Client API return/event posting; not displayed text |
| `InsertionReturned` | Includes activation/clipboard restoration waits when applicable; not displayed text |

The existing `firstFrameMs` starts at coordinator reception, `resultMs` includes
tail/stop/recognition/dispatch, and `insertionMs` includes queue wait and insertion
completion. The renamed log field `cloudQueuePeakBytes` includes in-flight PCM.
Failures may lack later events. Sessions without auto-paste have no insertion
event. Cloud finish events share a per-connection signpost ID; pair only matching
IDs when sessions overlap. Never infer visible-text latency from these logs alone.

The manual-input report retains an intermittent fresh-process short-capture
failure observed with reuse both off and on. Keep the strict lifecycle assertion;
do not accept a successful timing trace as proof of continuous audio.
