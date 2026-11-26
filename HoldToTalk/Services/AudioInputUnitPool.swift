import AVFoundation
import CoreAudio
import Foundation

struct AudioInputUnitConfiguration: Equatable {
    let deviceUID: String
    let deviceID: AudioDeviceID
    let sampleRate: Double
    let channels: AVAudioChannelCount
    let bufferFrames: UInt32

    static func current(device: AudioInputDevice) -> Self? {
        guard let format = AudioDeviceInspector.inputCaptureFormat(deviceID: device.deviceID) else { return nil }
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device.deviceID, &address, 0, nil, &size, &frames) == noErr else { return nil }
        return Self(deviceUID: device.id, deviceID: device.deviceID, sampleRate: format.sampleRate,
                    channels: format.channelCount, bufferFrames: frames)
    }
}

/// One exclusively leased, stopped unit. Generic storage permits device-free
/// lifecycle tests; AudioRecorder only returns successfully stopped HAL units.
final class AudioInputUnitPool<Resource: AnyObject & Sendable>: @unchecked Sendable {
    struct Lease {
        let resource: Resource?
        let configuration: AudioInputUnitConfiguration?
        fileprivate let generation: UInt64
    }
    private let lock = NSLock()
    private let retirement = DispatchQueue(label: "HoldToTalk.capture.unit-retirement", qos: .utility)
    private let monitor = AudioInputDeviceMonitor()
    private var cached: (Resource, AudioInputUnitConfiguration)?
    private var generation: UInt64 = 0

    init(observeDeviceChanges: Bool = true) {
        if observeDeviceChanges { monitor.start { [weak self] in self?.clear() } }
    }

    func take(for configuration: AudioInputUnitConfiguration?) -> Lease {
        let (previous, generation) = lock.withLock {
            let previous = cached
            cached = nil
            return (previous, self.generation)
        }
        if let configuration, previous?.1 == configuration {
            return Lease(resource: previous?.0, configuration: configuration, generation: generation)
        }
        retire(previous)
        return Lease(resource: nil, configuration: configuration, generation: generation)
    }

    func put(_ resource: Resource, lease: Lease, current: AudioInputUnitConfiguration?) {
        guard let configuration = lease.configuration, configuration == current else { return }
        let previous = lock.withLock { () -> (Resource, AudioInputUnitConfiguration)? in
            guard generation == lease.generation else { return nil }
            let previous = cached
            cached = (resource, configuration)
            return previous
        }
        retire(previous)
    }

    func clear() {
        let previous = lock.withLock {
            generation &+= 1
            let previous = cached
            cached = nil
            return previous
        }
        retire(previous)
    }

    private func retire(_ resource: (Resource, AudioInputUnitConfiguration)?) {
        retirement.async { withExtendedLifetime(resource) {} }
    }

    func shutdown() async {
        monitor.stop()
        clear()
        await withCheckedContinuation { continuation in
            retirement.async { continuation.resume() }
        }
    }
}
