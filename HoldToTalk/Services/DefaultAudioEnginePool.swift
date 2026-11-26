import AVFoundation
import Foundation

/// Transfers exclusive ownership of one stopped default-input engine between captures.
/// No microphone remains running while cached. Recording state and callbacks stay per session.
final class DefaultAudioEnginePool: @unchecked Sendable {
    struct Lease {
        let engine: AVAudioEngine?
        fileprivate let deviceUID: String?
        fileprivate let generation: UInt64
    }
    private let lock = NSLock()
    private let retirement = DispatchQueue(label: "HoldToTalk.capture.retirement", qos: .utility)
    private var cached: (engine: AVAudioEngine, deviceUID: String?)?
    private var generation: UInt64 = 0
    private var configurationObserver: NSObjectProtocol?

    init() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in self?.clear() }
    }

    deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    func take(for deviceUID: String?) -> Lease {
        let (previous, generation) = lock.withLock {
            let previous = cached
            cached = nil
            return (previous, self.generation)
        }
        let matching = deviceUID != nil && previous?.deviceUID == deviceUID
        return Lease(engine: matching ? previous?.engine : nil, deviceUID: deviceUID, generation: generation)
    }

    func put(_ engine: AVAudioEngine, lease: Lease) {
        guard !engine.isRunning, lease.deviceUID != nil else { return }
        let previous = lock.withLock { () -> (engine: AVAudioEngine, deviceUID: String?)? in
            guard lease.generation == generation else { return nil }
            let previous = cached
            cached = (engine, lease.deviceUID)
            return previous
        }
        withExtendedLifetime(previous) {}
    }

    func clear() {
        let previous = lock.withLock {
            generation &+= 1
            let previous = cached
            cached = nil
            return previous
        }
        // Engine disposal can synchronously talk to Core Audio; keep it off the UI thread.
        retirement.async { withExtendedLifetime(previous) {} }
    }

    func shutdown() async {
        clear()
        await withCheckedContinuation { continuation in
            retirement.async { continuation.resume() }
        }
    }
}
