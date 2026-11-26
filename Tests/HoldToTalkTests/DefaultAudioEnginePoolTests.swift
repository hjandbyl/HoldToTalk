import AVFoundation
import XCTest
@testable import HoldToTalk

/// These tests construct stopped graphs only; they never access an input node or microphone.
final class DefaultAudioEnginePoolTests: XCTestCase {
    func testCheckoutTransfersExclusiveOwnership() async {
        let pool = DefaultAudioEnginePool()
        let engine = AVAudioEngine()
        let empty = pool.take(for: "input-a")
        XCTAssertNil(empty.engine)
        pool.put(engine, lease: empty)
        let first = pool.take(for: "input-a")
        XCTAssertTrue(first.engine === engine)
        XCTAssertNil(pool.take(for: "input-a").engine)
        pool.put(engine, lease: first)
        XCTAssertTrue(pool.take(for: "input-a").engine === engine)
        await pool.shutdown()
    }

    func testDeviceChangeAndUnknownDeviceNeverReuseGraph() async {
        let pool = DefaultAudioEnginePool()
        pool.put(AVAudioEngine(), lease: pool.take(for: "input-a"))
        XCTAssertNil(pool.take(for: "input-b").engine)
        pool.put(AVAudioEngine(), lease: pool.take(for: nil))
        XCTAssertNil(pool.take(for: nil).engine)
        await pool.shutdown()
    }

    func testClearRejectsLateReturnFromActiveSession() async {
        let pool = DefaultAudioEnginePool()
        let activeLease = pool.take(for: "input-a")
        pool.clear()
        pool.put(AVAudioEngine(), lease: activeLease)
        XCTAssertNil(pool.take(for: "input-a").engine)
        await pool.shutdown()
    }

    func testConfigurationChangeInvalidatesCacheAndOutstandingLease() async {
        let pool = DefaultAudioEnginePool()
        let lease = pool.take(for: "input-a")
        pool.put(AVAudioEngine(), lease: lease)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: nil)
        XCTAssertNil(pool.take(for: "input-a").engine)
        pool.put(AVAudioEngine(), lease: lease)
        XCTAssertNil(pool.take(for: "input-a").engine)
        await pool.shutdown()
    }

    func testShutdownReleasesCachedEngine() async {
        let pool = DefaultAudioEnginePool()
        weak var retained: AVAudioEngine?
        autoreleasepool {
            let engine = AVAudioEngine()
            retained = engine
            pool.put(engine, lease: pool.take(for: "input-a"))
        }
        XCTAssertNotNil(retained)
        await pool.shutdown()
        XCTAssertNil(retained)
    }
}
