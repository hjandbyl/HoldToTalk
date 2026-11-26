import OSLog

/// Low-volume phase boundaries; never logs audio, transcripts, credentials or target content.
/// Instruments enables these on demand. Times are client-side observations only.
enum PerformanceTrace {
    static let signposter = OSSignposter(subsystem: "com.local.HoldToTalk", category: .pointsOfInterest)
}
