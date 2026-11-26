import AVFoundation
import XCTest
@testable import HoldToTalk

final class AudioInputUnitPoolTests: XCTestCase {
    private func configuration(_ uid: String = "device-a", id: UInt32 = 10,
                               rate: Double = 48_000, channels: UInt32 = 2,
                               frames: UInt32 = 512) -> AudioInputUnitConfiguration {
        .init(deviceUID: uid, deviceID: id, sampleRate: rate, channels: channels, bufferFrames: frames)
    }

    func testExclusiveCheckoutAndDeviceBinding() async {
        let pool = AudioInputUnitPool<TestInputUnit>(observeDeviceChanges: false)
        let key = configuration()
        let resource = TestInputUnit()
        pool.put(resource, lease: pool.take(for: key), current: key)
        let lease = pool.take(for: key)
        XCTAssertTrue(lease.resource === resource)
        XCTAssertNil(pool.take(for: key).resource)
        pool.put(resource, lease: lease, current: key)
        XCTAssertNil(pool.take(for: configuration("device-b")).resource)
        await pool.shutdown()
    }

    func testReconnectedDeviceAndFormatChangesDiscardUnit() async {
        let pool = AudioInputUnitPool<TestInputUnit>(observeDeviceChanges: false)
        let key = configuration()
        for changed in [configuration(id: 11), configuration(rate: 16_000),
                        configuration(channels: 1), configuration(frames: 1_024)] {
            pool.put(TestInputUnit(), lease: pool.take(for: key), current: key)
            XCTAssertNil(pool.take(for: changed).resource)
            let active = pool.take(for: key)
            pool.put(TestInputUnit(), lease: active, current: changed)
            XCTAssertNil(pool.take(for: key).resource)
        }
        await pool.shutdown()
    }

    func testUnavailableConfigurationAndLateReturnNeverRecache() async {
        let pool = AudioInputUnitPool<TestInputUnit>(observeDeviceChanges: false)
        let key = configuration()
        let lease = pool.take(for: key)
        pool.clear() // Pause, permission change or device notification during capture.
        pool.put(TestInputUnit(), lease: lease, current: key)
        XCTAssertNil(pool.take(for: key).resource)
        pool.put(TestInputUnit(), lease: pool.take(for: nil), current: nil)
        XCTAssertNil(pool.take(for: nil).resource)
        pool.put(TestInputUnit(), lease: pool.take(for: key), current: nil)
        XCTAssertNil(pool.take(for: key).resource)
        await pool.shutdown()
    }

    func testShutdownReleasesResourceAndRejectsOutstandingLease() async {
        let pool = AudioInputUnitPool<TestInputUnit>(observeDeviceChanges: false)
        let key = configuration()
        let outstanding = pool.take(for: key)
        weak var retained: TestInputUnit?
        autoreleasepool {
            let object = TestInputUnit()
            retained = object
            pool.put(object, lease: pool.take(for: key), current: key)
        }
        XCTAssertNotNil(retained)
        await pool.shutdown()
        XCTAssertNil(retained)
        pool.put(TestInputUnit(), lease: outstanding, current: key)
        XCTAssertNil(pool.take(for: key).resource)
    }

    func testClosingCallbackGatePreservesAcceptedFinalPCMAndSeparatesSessions() throws {
        let gate = AudioCallbackGate()
        XCTAssertFalse(gate.enter())
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        for session in 0..<2 {
            let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024)!
            input.frameLength = 1_024
            for channel in 0..<2 {
                for index in 0..<1_024 { input.floatChannelData![channel][index] = Float(session * 2_048 + channel * 1_024 + index) }
            }
            let output = FixedPCMSink()
            let ring = try AudioCaptureBuffer(format: format, consume: { output.append($0) },
                failure: { _ in XCTFail("Unexpected capture failure") })
            gate.open()
            XCTAssertTrue(gate.enter()) // Final hardware callback entered before stop.
            gate.close()
            XCTAssertFalse(gate.isDrained)
            XCTAssertFalse(gate.enter()) // A late callback cannot reach either session.
            ring.append(input)
            gate.leave()
            gate.closeAndWait()
            try ring.close()
            XCTAssertTrue(gate.isDrained)
            XCTAssertEqual(output.samples, (0..<1_024).map { Float(session * 2_048 + $0) })
        }
    }

    func testGateWaitsForInFlightCallbackAndResetsFailureNextSession() async {
        let gate = AudioCallbackGate()
        gate.open()
        XCTAssertTrue(gate.enter())
        gate.markFailed()
        gate.close()
        let finished = AsyncResult<Void>()
        Task.detached { gate.closeAndWait(); finished.resolve(.success(())) }
        XCTAssertFalse(gate.isDrained)
        XCTAssertTrue(gate.failed)
        gate.leave()
        _ = try? await finished.value()
        gate.open()
        XCTAssertFalse(gate.failed)
        XCTAssertTrue(gate.enter())
        gate.leave()
        gate.closeAndWait()
    }

    func testConcurrentCallbackCannotReadRetiredSessionDuringRebinding() async throws {
        let gate = AudioCallbackGate()
        let slot = CallbackSessionSlot()
        let stop = CallbackStopFlag()
        let callback = Task.detached { () -> Int in
            var count = 0
            while !stop.isSet {
                if gate.enter() {
                    XCTAssertGreaterThanOrEqual(slot.session, 0)
                    count += 1
                    gate.leave()
                }
            }
            return count
        }
        defer { stop.set(); gate.closeAndWait() }
        for session in 0..<200 {
            slot.session = session
            gate.open()
            try await Task.sleep(for: .microseconds(50))
            gate.closeAndWait()
            slot.session = -1 // Represents releasing the old callback's context.
        }
        stop.set()
        let delivered = await callback.value
        XCTAssertGreaterThan(delivered, 0)
        XCTAssertTrue(gate.isDrained)
    }
}

private final class FixedPCMSink: @unchecked Sendable {
    var samples: [Float] = []
    func append(_ buffer: AVAudioPCMBuffer) {
        samples += Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}

private final class TestInputUnit: @unchecked Sendable {}

private final class CallbackSessionSlot: @unchecked Sendable { var session = -1 }
private final class CallbackStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isSet: Bool { lock.withLock { stopped } }
    func set() { lock.withLock { stopped = true } }
}
