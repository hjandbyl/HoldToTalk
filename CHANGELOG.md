# Changelog

All notable changes to HoldToTalk will be documented in this file.

The format is based on Keep a Changelog, and this project uses semantic versioning.

## [Unreleased]

## [0.2.6] - 2026-11-30

### Changed

- Redesigned the floating transcription overlay to start as a compact waveform
  and expand as text arrives. The overlay uses native Liquid Glass where available
  and keeps keyboard focus in the active app.
- On macOS 15 and later, animate only newly appended or revised transcript text
  while preserving the shared prefix. The overlay honors Reduce Motion for this
  text reveal and keeps the latest words visible when the line reaches its width limit.
- Also reuse one stopped, device-bound HAL AudioUnit when a microphone is selected
  manually. Validate its device and format before reuse, drain callbacks before
  rebinding sessions, and invalidate the cache on device/permission changes,
  pause and shutdown. Recording stays stopped between sessions.
  On the measured Wireless Mic Rx, warm first-frame medians fell by 33–41 ms
  (31–34%) in separate streaming/file capture comparisons. First-use improvement
  is unconfirmed; validation limits are in `script/performance/MANUAL_INPUT_REPORT.md`.
- Reuse one stopped default-input audio engine between dictation sessions to avoid
  rebuilding the Core Audio input graph. Invalidate it on configuration/permission
  changes, pause and shutdown; keep recording buffers and callbacks per session.
  On the measured Wireless Mic Rx setup, warm first-frame latency fell by 47 ms
  (17%); first-use latency remains unchanged. See `script/performance/REPORT.md`.
### Engineering

- Added regression tests for streaming transcript appends, revisions, and resets.
- Added low-volume performance signposts and opt-in Release replay/profile scripts.
  Clarified telemetry boundaries and renamed the cloud buffer log field to
  `cloudQueuePeakBytes` so it cannot be mistaken for process memory.

## [0.2.4] - 2026-10-18

### Added

- Added Qwen-Audio 3.1 ASR Flash Message as the default Qwen cloud model, with task-start acknowledgement, binary PCM streaming, sentence revisions, and confirmed multi-sentence results. The existing Qwen Realtime model remains selectable and uses the same saved API key.

### Changed

- Replaced the shared controller with an application composition root, feature stores, and independently owned dictation sessions with capture-order text insertion and configuration snapshots.
- Moved recording file writes and conversion behind a preallocated two-second PCM pool, bounded cloud buffers to ten seconds, and replaced per-chunk main-actor tasks with a single network sender per session.
- Limited local recognition to one serial worker and one cached model/language combination, and added per-session timing and resource diagnostics.
- Made diagnostic recording retention opt-in, and added a content-free performance sampler with per-engine P50/P95 and regression comparisons.

### Fixed

- Resolved signing certificates to their SHA-1 fingerprints in the build script, avoiding code-signing failures caused by non-ASCII certificate names while preserving certificate selection and explicit overrides.
- Made microphone waveforms analyze every input channel, combine frequency-band energy without phase cancellation, and normalize quieter input with up to 24 dB of display-only gain. A -60 dBFS noise gate keeps silence quiet, and each recording resets its gain reference. Recorded audio and recognition input are unchanged.
- Persisted the selected recognition engine whenever it changes and restored it on launch, including changes made when saving engine credentials. Qwen and local recognition no longer reset to Doubao after restarting the app.
- Added the existing SwiftPM test directory to Xcode's synchronized project navigator so test sources are visible and new test files appear automatically.
- Isolated overlapping cloud recordings, propagated network failures and timeouts, and prevented late callbacks, cancelled sessions, and stale model downloads from overwriting newer work.
- Waited for capture buffers to drain before finalizing audio and ensured session tasks, connections, and temporary recordings are cleaned up on errors and shutdown.
- Protected model installation through staged validation, debounced each engine's credential edits independently, and prevented text insertion from falling through to an unrelated app when its target exits.
- Ended recording immediately on cloud receive errors, retired failed idle connections, reported missing startup permissions, and restored temporary pasteboard contents before cancelled insertion exits.
- Removed the redundant window title bar and its stray separator while keeping window controls in the sidebar, and added an Overview heading in the page content to match the other sections.
- Replaced tinted Liquid Glass content cards with neutral system materials, reserving glass for native navigation and the primary recording control.

### Engineering

- Added a SwiftPM XCTest entry point with isolated transcript policy tests and a test script that resolves the existing sherpa runtime without launching the app.
- Expanded regression coverage to session ordering, cancellation, buffering, network failures/timeouts, model installation, credential debouncing, and clipboard protection, with complete strict-concurrency checking and Thread Sanitizer coverage for the concurrent audio primitives.

## [0.2.3] - 2026-09-23

### Fixed

- Reconciled held modifier shortcuts against the current system key state so an occasionally missed Fn release event cannot leave recording and its overlay active, and capped the overlay's post-release lifetime while recognition finishes.
- Used the system-default Liquid Glass appearance for the transcription overlay without custom background sampling, tinting, or app-calculated light/dark decisions.

## [0.2.2] - 2026-09-22

### Fixed

- Captured explicitly selected microphones through a device-bound Core Audio input unit, preventing the audio engine from silently falling back to the system-default Bluetooth input.
- Restored automatic text insertion in web-based editors such as ChatGPT by sending Unicode keyboard input events that trigger the editor without modifying the clipboard, while retaining the paste shortcut only as a fallback.

## [0.2.1] - 2026-09-15

### Added

- Added Accessibility-based text insertion that writes directly to the focused UI element when the app has Accessibility permission, falling back to the paste shortcut otherwise.

### Changed

- Preserved the entire general pasteboard across paste-based text injection and restored it sooner after the paste instead of keeping only the previous text string.
- Moved input level and spectrum analysis off the audio capture path onto a dedicated background queue, coalescing pending analyses so only the latest sample reaches the UI.
- Reduced the spectrum FFT buffer size and band count and computed the recording level with a vDSP RMS routine so capture keeps up with a lighter workload.
- Rendered the recording waveform in a single asynchronous Canvas pass with a shared gradient instead of one SwiftUI capsule per bar.
- Reused the transcription overlay panel and its presentation state across recordings so the glass surface stays settled between sessions.

### Fixed

- Skipped negligible input level and spectrum updates so idle input no longer forces repeated UI invalidations.

## [0.2.0] - 2026-09-10

### Changed

- Updated the native project metadata and source build requirements for Xcode 27.
- Adopted native Liquid Glass surfaces and the system-provided floating sidebar on current macOS releases while retaining material fallbacks for macOS 14 through 25.
- Switched app packaging to the native Xcode target so packaged binaries retain Xcode 27 SDK metadata instead of being marked as linked against macOS 14 by SwiftPM.

### Fixed

- Made nested task capture ownership explicit so Xcode 27's Swift 6.4 compiler builds the app without implicit strong-capture warnings.
- Returned sidebar presentation, visibility, and sizing to `NavigationSplitView`'s automatic system policy instead of imposing competing width and presentation constraints.
- Removed full-window background-extension sampling, width-sensitive lazy grids, and redundant app-level visibility invalidation from the sidebar transition path, then grouped adjacent glass surfaces for efficient native compositing.
- Restored the sidebar's native navigation title and removed the custom detail gradient that was tinting the translucent system sidebar.
- Kept the native sidebar permanently visible, removed its system toggle, and disabled collapse on its underlying native split-view item to avoid the affected transition entirely.

## [0.1.9] - 2026-09-09

### Changed

- Reduced the delay between releasing the shortcut and automatic text insertion by ending non-Bluetooth recordings immediately, streaming cloud audio in 100 ms chunks, prewarming the selected local-recognition language, removing recording diagnostics from the critical path, reacting to cloud completion events immediately, and skipping app-activation wait time when the insertion target is already active. Bluetooth microphones retain their longer tail window to avoid clipping buffered speech.

## [0.1.8] - 2026-09-01

### Changed

- Redesigned the status bar panel as a window-style menu with icons and a compact layout, so it stays open after selecting a microphone and additional controls remain immediately available.
- Streamed long recordings through chunked reads instead of loading the whole file into memory when computing last-recording stats and when transcribing with local sherpa-onnx models.
- Replaced per-sample loops with Accelerate (vDSP) routines for audio level, spectrum, recording analysis, and stereo-to-mono downmix, and reused analysis buffers to cut CPU and allocation pressure during capture.
- Shared a single observable input level/spectrum state between the settings level meter and the recording overlay, throttled to about 20 updates per second to keep the UI responsive.
- Moved last-recording audio analysis off the main actor so the interface no longer blocks right after a recording.
- Throttled local model download progress callbacks so they do not flood the UI.

### Fixed

- Reduced Bluetooth microphone capture latency and added a short release-tail window so headset buffering is less likely to drop the beginning or end of hold-to-talk speech without keeping the microphone active while idle.
- Refreshed the microphone list immediately when audio devices are added or removed instead of only on a fixed timer, and refreshed permission and model state when the app becomes active.
- Stopped permission polling once all required permissions were granted, and prevented deleting a local model while recording or transcribing with a visible in-progress state.

## [0.1.7] - 2026-08-10

### Fixed

- Fixed manually selected microphones failing to capture when their input sample rate differs from the current output device by configuring the tap from the microphone's hardware format and initializing recording outputs from the first captured buffer.
- Restored a selected USB microphone after a hub reconnect when macOS assigns it a new Core Audio UID, provided there is exactly one matching device name.

## [0.1.6] - 2026-07-22

### Fixed

- Remember a manually selected microphone while it is disconnected, temporarily fall back to automatic input, and restore the preferred microphone when it reconnects.

## [0.1.5] - 2026-06-11

### Added

- Added microphone selection to the status bar menu with the current input shown in the top-level menu title.
- Added manual microphone input selection with an automatic system-default option.
- Added a temporary API key reveal button for cloud recognition credentials.
- Added generated template menu bar icons that match the app icon's voice-mark style.

### Changed

- Filtered Core Audio default aggregate input devices from user-facing microphone choices.
- Tightened the settings microphone refresh button layout so it stays next to the device picker.
- Removed the menu bar permissions request action so permission management stays in the main window.
- Documented the requirement to update `CHANGELOG.md` before every commit.
- Switched the menu bar extra from SF Symbols to generated asset-catalog template images.

### Fixed

- Fixed a settings view crash caused by AppStorage-backed SwiftUI pickers when opening the Settings section.

## [0.1.4] - 2026-06-01

### Changed

- Reworked the recording overlay waveform into a live FFT-driven red bar visualizer with mirrored low-to-high frequency bands.
- Replaced custom menu bar template image assets with SF Symbol status icons for idle, recording, and transcribing states.
- Redesigned the app icon as a minimal dark voice mark with a recording-accent hold indicator.
- Centralized recording accent colors in asset catalog color sets and reused them across the overlay, main UI, and icon generation.
- Updated icon generation so the app icon reads recording accent colors from asset catalog assets.

### Removed

- Removed generated menu bar template image assets now covered by SF Symbols.

## [0.1.3] - 2026-05-22

This release broadens recognition choices and cleans up the native macOS project layout. It adds Qwen cloud ASR, expands local offline ASR with Whisper models, and keeps the package-first SwiftPM workflow aligned with the Xcode app target.

### Added

- Added Qwen3-ASR Flash Realtime as a cloud recognition engine through the raw DashScope WebSocket protocol.
- Added separate Keychain storage and settings UI for Qwen-ASR API keys.
- Added Qwen-ASR language selection for automatic detection, Mandarin, Cantonese, and English.
- Added Whisper Tiny, Base, Small, and Medium int8 models to local recognition through sherpa-onnx.
- Added multilingual Whisper language selection for local offline recognition.

### Changed

- Reorganized the project to use root-level `HoldToTalk` and `CSherpaOnnx` target folders instead of a `Sources` wrapper directory.
- Migrated app images and icons to `HoldToTalk/Assets.xcassets`.
- Removed duplicated loose resource files from the app source tree.
- Updated the local build script to compile the asset catalog with `actool`.
- Converted the Xcode project to a native app target using file system synchronized groups.
- Added repository guidance for AI coding agents and included it in the Xcode navigator.
- Updated local model metadata and sherpa-onnx recognizer setup so each local model family can provide its own token files, model files, and language hints.

## [0.1.2] - 2026-05-20

### Added

- Initial changelog.
