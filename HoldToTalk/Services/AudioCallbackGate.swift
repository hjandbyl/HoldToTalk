import CSherpaOnnx
import Foundation

/// Lifecycle calls may wait; the audio callback only performs bounded atomics.
final class AudioCallbackGate: @unchecked Sendable {
    private let state = HTTAudioCallbackGateCreate()!
    deinit { HTTAudioCallbackGateDestroy(state) }

    func enter() -> Bool { HTTAudioCallbackEnter(state) }
    func leave() { HTTAudioCallbackLeave(state) }
    func close() { HTTAudioCallbackClose(state) }
    var isDrained: Bool { HTTAudioCallbackDrained(state) }
    var failed: Bool { HTTAudioCallbackFailed(state) }
    func markFailed() { HTTAudioCallbackSetFailed(state, true) }

    func open() {
        HTTAudioCallbackSetFailed(state, false)
        // Closed callbacks cannot touch the handler. Wait only on the lifecycle
        // queue if a late, rejected callback is finishing its atomic bookkeeping.
        while !HTTAudioCallbackTryOpen(state) { Thread.sleep(forTimeInterval: 0.0001) }
    }

    func closeAndWait() {
        close()
        while !isDrained { Thread.sleep(forTimeInterval: 0.0001) }
    }
}
