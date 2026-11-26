import AVFoundation
import Darwin
import Security
import LocalAuthentication
import ApplicationServices
import XCTest
@testable import HoldToTalk

/// Opt-in measurements, never part of the ordinary microphone/network-free test run.
/// See script/performance/README.md. PERF rows are raw samples, not XCTest timing.
final class PerformanceReplayTests: XCTestCase {
    private let environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("HTT_PERF") }
    private func enabled(_ mode: String) throws {
        guard environment["HTT_PERF"] == mode else { throw XCTSkip("Opt-in performance replay") }
    }
    private func fixture() throws -> URL {
        URL(fileURLWithPath: try XCTUnwrap(environment["HTT_PERF_WAV"]))
    }
    private func captureDevice() throws -> AudioInputDevice {
        if let uid = environment["HTT_PERF_DEVICE_UID"] {
            return try XCTUnwrap(AudioDeviceInspector.inputDevice(uid: uid), "Requested performance input is unavailable")
        }
        return try XCTUnwrap(AudioDeviceInspector.defaultInputDevice())
    }
    private func now() -> Double { ProcessInfo.processInfo.systemUptime }
    private func sample(_ name: String, _ values: [String: Any] = [:]) {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        var row = values
        row["name"] = name
        row["uptime"] = now()
        row["pid"] = getpid()
        row["variant"] = environment["HTT_PERF_LABEL"] ?? "unspecified"
        row["cpuMs"] = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1_000
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000
        row["processPeakRSSBytes"] = usage.ru_maxrss
        if status == KERN_SUCCESS { row["residentBytes"] = info.resident_size }
        print("PERF " + String(data: try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), encoding: .utf8)!)
        fflush(stdout)
    }

    func testLocalReplay() async throws {
        try enabled("local")
        let url = try fixture()
        let client = SherpaOnnxClient()
        let repetitions = Int(environment["HTT_PERF_N"] ?? "10")!
        sample("idleBefore")
        try await Task.sleep(for: .seconds(3))
        sample("idleAfter")
        let preload = now()
        try await client.preload(model: .defaultModel, language: "auto")
        sample("preload", ["ms": (now() - preload) * 1_000])
        try await Task.sleep(for: .seconds(3))
        sample("preloadedIdleAfter")
        for index in 0..<repetitions {
            let start = now()
            let text = try await client.transcribe(audioURL: url, language: "auto", model: .defaultModel)
            sample("decode", ["index": index, "ms": (now() - start) * 1_000, "text": text])
            XCTAssertFalse(text.isEmpty)
            if let expected = environment["HTT_PERF_EXPECTED"] { XCTAssertEqual(text, expected) }
        }
        await client.clearCache()
        sample("cacheCleared")
    }

    @MainActor
    func testCoordinatorReplay() async throws {
        try enabled("coordinator")
        let url = try fixture()
        let local = SherpaOnnxClient()
        let diagnostics = DiagnosticsStore(defaults: UserDefaults(suiteName: "HoldToTalk-perf-\(UUID())")!)
        let recording = RecordingStore()
        let injector = FakeInjector()
        let coordinator = DictationCoordinator(recording: recording, diagnostics: diagnostics,
            makeCapture: { ReplayCapture(url: url) }, makeCloud: { _ in FakeCloudRecognizer() },
            local: local, injector: injector)
        let configuration = SessionConfiguration(engine: .sherpaOnnx, language: .auto, model: .defaultModel,
            inputDeviceUID: nil, target: nil, trigger: .manual, autoPaste: true,
            removesTrailingSentencePeriod: false, tailPadding: 0, retainDiagnosticAudio: false)
        let count = Int(environment["HTT_PERF_N"] ?? "6")!
        sample("coordinatorStart")
        for index in 0..<count {
            coordinator.start(configuration)
            try await Task.sleep(for: .milliseconds(250))
            let released = now()
            coordinator.release()
            // Pairs deliberately overlap to exercise ordered insertion with a real recognizer.
            if index % 2 == 1 || index == count - 1 {
                while coordinator.outstandingCount > 0 { try await Task.sleep(for: .milliseconds(2)) }
                sample("coordinatorDrained", ["index": index, "lastReleaseToDrainMs": (now() - released) * 1_000])
            } else {
                while recording.isRecording { try await Task.sleep(for: .milliseconds(2)) }
            }
        }
        for metric in diagnostics.metrics {
            sample("session", ["resultMs": metric.resultMilliseconds ?? -1,
                               "resultToInsertReturnMs": metric.insertionMilliseconds ?? -1,
                               "cloudQueuePeakBytes": metric.bufferedBytes, "outcome": metric.outcome])
        }
        XCTAssertEqual(injector.texts.count, count)
        XCTAssertEqual(Set(injector.texts).count, 1)
        await coordinator.shutdown()
        await local.clearCache()
        sample("coordinatorShutdown")
    }

    func testCloudReplay() async throws {
        try enabled("cloud")
        // Do not prompt or print credentials. The harness uses only the configured service.
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "HoldToTalk.volcengine",
            kSecAttrAccount as String: "api-key", kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        sample("cloudCredentialAccess", ["status": status])
        guard status == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw XCTSkip("Cloud credential unavailable to replay process (status \(status))")
        }
        let audio = try AVAudioFile(forReading: fixture(), commonFormat: .pcmFormatInt16, interleaved: true)
        XCTAssertEqual(audio.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(audio.processingFormat.channelCount, 1)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1_600))
        for index in 0..<Int(environment["HTT_PERF_N"] ?? "3")! {
            audio.framePosition = 0
            let client = StreamingRecognitionSession(engine: .volcengine, apiKey: key)
            let start = now()
            if index > 0 { try await client.prepare(language: .auto) }
            let prepared = now()
            try await client.start(language: .auto) { _ in }
            let ready = now()
            var bytes = 0
            var sendMs = 0.0
            while audio.framePosition < audio.length {
                try audio.read(into: buffer, frameCount: 1_600)
                let chunk = Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2)
                let send = now()
                try await client.sendAudio(chunk)
                sendMs += (now() - send) * 1_000
                bytes += chunk.count
                try await Task.sleep(for: .seconds(Double(buffer.frameLength) / 16_000))
            }
            let released = now()
            let text = try await client.finish(finalAudio: nil)
            sample("cloud", ["index": index, "prepareMs": (prepared - start) * 1_000,
                             "startMs": (ready - prepared) * 1_000, "sendMs": sendMs,
                             "finishToResultMs": (now() - released) * 1_000, "bytes": bytes, "text": text])
            XCTAssertEqual(bytes, Int(audio.length) * 2)
            XCTAssertFalse(text.isEmpty)
        }
    }

    func testCaptureStartup() async throws {
        try enabled("capture")
        let authorization = AVCaptureDevice.authorizationStatus(for: .audio)
        sample("permissions", ["microphone": authorization.rawValue,
                               "accessibility": PermissionHelper.isAccessibilityTrusted])
        guard authorization == .authorized else { throw XCTSkip("Microphone not authorized for this test process") }
        let device = try captureDevice()
        let pool = environment["HTT_PERF_POOL"] == "1" ? DefaultAudioEnginePool() : nil
        let unitPool = environment["HTT_PERF_POOL"] == "1" ? AudioInputUnitPool<AudioUnitInputCapture>() : nil
        if let delay = environment["HTT_PERF_PROFILE_DELAY_SECONDS"].flatMap(Double.init) {
            try await Task.sleep(for: .seconds(delay))
        }
        sample("captureBatchStart")
        for index in 0..<Int(environment["HTT_PERF_N"] ?? "6")! {
            let useDefault = environment["HTT_PERF_EXPLICIT_ONLY"] != "1"
                && (environment["HTT_PERF_DEFAULT_ONLY"] == "1" || index.isMultiple(of: 2))
            let capture = AudioCaptureService(enginePool: pool, unitPool: unitPool)
            let bytes = CaptureByteCount()
            let audio: (@Sendable (Data) -> Void)?
            if environment["HTT_PERF_CAPTURE_STREAM"] == "1" { audio = { data in bytes.append(data) } }
            else { audio = nil }
            let frame = AsyncResult<Double>()
            let start = now()
            let url = try await capture.start(inputDeviceUID: useDefault ? nil : device.id,
                audio: audio, analysis: { _ in }, failure: { frame.resolve(.failure($0)) },
                firstFrame: { frame.resolve(.success(ProcessInfo.processInfo.systemUptime)) })
            let started = now()
            defer { try? FileManager.default.removeItem(at: url) }
            let first: Double
            do { first = try await withDictationTimeout(seconds: 5) { try await frame.value() } }
            catch {
                _ = await capture.stop(heldDuration: now() - start)
                await pool?.shutdown()
                await unitPool?.shutdown()
                throw error
            }
            try await Task.sleep(for: .milliseconds(500))
            let stopping = now()
            let result = await capture.stop(heldDuration: now() - start)
            let stopped = now()
            sample("capture", ["index": index, "backend": useDefault ? "defaultEngine" : "explicitAudioUnit",
                               "device": device.name, "startMs": (started - start) * 1_000,
                               "firstFrameMs": (first - start) * 1_000,
                               "stopMs": (stopped - stopping) * 1_000, "summary": result?.summary ?? "missing",
                               "streaming": audio != nil, "streamedBytes": bytes.count + (result?.finalAudio.count ?? 0)])
            XCTAssertNil(result?.failure)
            if audio != nil {
                let file = try AVAudioFile(forReading: url)
                let expected = Double(file.length) / file.fileFormat.sampleRate * 32_000
                let streamed = bytes.count + (result?.finalAudio.count ?? 0)
                sample("capturePCMIntegrity", ["index": index, "frames": file.length,
                    "sampleRate": file.fileFormat.sampleRate, "streamedBytes": streamed,
                    "fileEquivalentPCMBytes": expected])
                XCTAssertGreaterThan(file.length, AVAudioFramePosition(file.fileFormat.sampleRate * 0.45))
                XCTAssertLessThan(abs(Double(streamed) - expected), 64)
            }
        }
        sample("captureBatchStopped")
        try await Task.sleep(for: .seconds(Double(environment["HTT_PERF_IDLE_SECONDS"] ?? "3")!))
        sample("captureIdleAfter")
        await pool?.shutdown()
        await unitPool?.shutdown()
        sample("capturePoolCleared")
    }

    func testExplicitCaptureLifecycle() async throws {
        try enabled("explicit-lifecycle")
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw XCTSkip("Microphone not authorized") }
        let primary = try captureDevice()
        let secondary = AudioDeviceInspector.inputDevices().first {
            $0.id != primary.id && $0.id == "BuiltInMicrophoneDevice"
        }
        let pool = AudioInputUnitPool<AudioUnitInputCapture>()
        let reusing = environment["HTT_PERF_POOL"] != "0"
        let hold = Double(environment["HTT_PERF_HOLD_SECONDS"] ?? "0.22")!
        var weakUnits: [WeakInputUnit] = []
        // Same device, another device, then return; clear during an active capture
        // also exercises a cancelled/retired session's late return.
        let sequence = [primary, primary, secondary ?? primary, primary, primary, primary]
        do {
            for (index, device) in sequence.enumerated() {
                let capture = AudioCaptureService(unitPool: reusing ? pool : nil)
                let frame = AsyncResult<Double>()
                let bytes = CaptureByteCount()
                let start = now()
                let url = try await capture.start(inputDeviceUID: device.id, audio: { bytes.append($0) },
                    analysis: { _ in }, failure: { frame.resolve(.failure($0)) },
                    firstFrame: { frame.resolve(.success(ProcessInfo.processInfo.systemUptime)) })
                let started = now()
                defer { try? FileManager.default.removeItem(at: url) }
                let first: Double
                do {
                    first = try await withDictationTimeout(seconds: 5) { try await frame.value() }
                    if index == 4 { pool.clear() }
                    try await Task.sleep(for: .seconds(hold))
                } catch {
                    _ = await capture.stop(heldDuration: 0)
                    throw error
                }
                let stopping = now()
                let stopped = await capture.stop(heldDuration: hold)
                let recording = try XCTUnwrap(stopped)
                XCTAssertNil(recording.failure)
                let file = try AVAudioFile(forReading: url)
                let configuration = try XCTUnwrap(AudioInputUnitConfiguration.current(device: device))
                XCTAssertEqual(file.fileFormat.sampleRate, configuration.sampleRate)
                XCTAssertEqual(file.fileFormat.channelCount, configuration.channels)
                XCTAssertGreaterThan(file.length, AVAudioFramePosition(configuration.sampleRate * (hold - 0.04)))
                let streamed = bytes.count + recording.finalAudio.count
                let expected = Double(file.length) / configuration.sampleRate * 32_000
                // AVAudioConverter's existing priming can retain a short filter tail;
                // verify both full file capture and the separately converted stream.
                XCTAssertLessThan(abs(Double(streamed) - expected), 64)
                let lease = pool.take(for: configuration)
                if index == 4 || !reusing {
                    XCTAssertNil(lease.resource, "A clear during capture must reject its late return")
                } else {
                    let unit = try XCTUnwrap(lease.resource)
                    XCTAssertTrue(unit.isReusable)
                    weakUnits.append(WeakInputUnit(unit))
                    pool.put(unit, lease: lease, current: configuration)
                }
                sample("explicitLifecycle", ["index": index, "device": device.name, "frames": file.length,
                    "sampleRate": configuration.sampleRate, "channels": configuration.channels,
                    "streamedBytes": streamed, "fileEquivalentPCMBytes": expected,
                    "clearedDuringCapture": index == 4, "pool": reusing,
                    "startMs": (started - start) * 1_000, "firstFrameMs": (first - start) * 1_000,
                    "firstFrameToStopMs": (stopping - first) * 1_000, "requestedHoldMs": hold * 1_000])
            }
            let unavailable = AudioCaptureService(unitPool: pool)
            do {
                _ = try await unavailable.start(inputDeviceUID: "HoldToTalk-performance-missing-device",
                    audio: nil, analysis: { _ in }, failure: { _ in }, firstFrame: {})
                XCTFail("Unavailable explicit input must fail rather than fall back")
            } catch { sample("explicitUnavailableDeviceRejected") }
        } catch {
            await pool.shutdown()
            throw error
        }
        await pool.shutdown()
        XCTAssertTrue(weakUnits.allSatisfy { $0.value == nil })
        sample("explicitLifecycleShutdown", ["secondaryDeviceExercised": secondary != nil])
    }

    @MainActor
    func testTargetReplay() async throws {
        try enabled("target")
        let pid = Int32(try XCTUnwrap(environment["HTT_PERF_TARGET_PID"]))!
        let application = try XCTUnwrap(NSRunningApplication(processIdentifier: pid))
        guard application.bundleIdentifier == "com.apple.TextEdit" else {
            throw XCTSkip("The target must be the dedicated TextEdit document")
        }
        let target = InsertionTarget(processIdentifier: pid, bundleIdentifier: application.bundleIdentifier, name: "TextEdit")
        let injector = TextInjector()
        let client = SherpaOnnxClient()
        let url = try fixture()
        let app = AXUIElementCreateApplication(pid)
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value
        }
        let window = try XCTUnwrap(attribute(app, kAXFocusedWindowAttribute)) as! AXUIElement
        let title = attribute(window, kAXTitleAttribute) as? String ?? ""
        guard title.contains("HoldToTalk-Performance") else { throw XCTSkip("Open the dedicated empty performance document first") }
        let field = try XCTUnwrap(attribute(app, kAXFocusedUIElementAttribute)) as! AXUIElement
        var expected = attribute(field, kAXValueAttribute) as? String ?? ""
        guard expected.isEmpty else { throw XCTSkip("Performance document must be empty") }
        for index in 0..<6 {
            let released = now() // Fixed-file availability, not physical key release.
            let text = try await client.transcribe(audioURL: url, language: "auto", model: .defaultModel)
            let resultAt = now()
            let outcome = try await injector.insert(text, target: target)
            let returned = now()
            expected += text
            while attribute(field, kAXValueAttribute) as? String != expected, now() - returned < 2 {
                try await Task.sleep(for: .milliseconds(2))
            }
            XCTAssertEqual(attribute(field, kAXValueAttribute) as? String, expected)
            sample("targetObserved", ["index": index, "resultMs": (resultAt - released) * 1_000,
                                     "insertCallMs": (returned - resultAt) * 1_000,
                                     "fileReadyToAXValueMs": (now() - released) * 1_000,
                                     "outcome": String(describing: outcome)])
        }
        await client.clearCache()
    }
}

private final class CaptureByteCount: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = 0
    var count: Int { lock.withLock { bytes } }
    func append(_ data: Data) { lock.withLock { bytes += data.count } }
}

private final class WeakInputUnit {
    weak var value: AudioUnitInputCapture?
    init(_ value: AudioUnitInputCapture) { self.value = value }
}

private final class ReplayCapture: RecordingCapture, @unchecked Sendable {
    private let source: URL
    private let destination = FileManager.default.temporaryDirectory.appendingPathComponent("HoldToTalk-perf-\(UUID()).wav")
    init(url: URL) { source = url }
    func start(inputDeviceUID: String?, audio: (@Sendable (Data) -> Void)?,
               analysis: @escaping @Sendable (AudioInputAnalysis) -> Void,
               failure: @escaping @Sendable (Error) -> Void,
               firstFrame: @escaping @Sendable () -> Void) async throws -> URL {
        try FileManager.default.copyItem(at: source, to: destination)
        firstFrame() // Replay-ready boundary only; not a hardware frame.
        return destination
    }
    func stop(heldDuration: TimeInterval) async -> CapturedRecording? {
        CapturedRecording(url: destination, finalAudio: Data(), summary: "fixed-file replay")
    }
    deinit { try? FileManager.default.removeItem(at: destination) }
}
