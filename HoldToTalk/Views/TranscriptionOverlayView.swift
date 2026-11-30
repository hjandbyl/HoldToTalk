import SwiftUI

struct TranscriptionOverlayView: View {
    @ObservedObject var recording: RecordingStore
    @ObservedObject var liveTranscription: LiveTranscriptionState
    @ObservedObject var presentation: TranscriptionOverlayPresentation
    @Environment(\.colorScheme) private var colorScheme

    private let surfaceHeight: CGFloat = 60
    private let maxSurfaceWidth: CGFloat = 560
    private let shadowMargin: CGFloat = 40
    private let compactWaveformWidth: CGFloat = 46
    private let waveformWidth: CGFloat = 56
    private let horizontalPadding: CGFloat = 16
    private let contentSpacing: CGFloat = 14
    private let surfaceMorphAnimation = Animation.spring(duration: 0.28, bounce: 0.0)

    private var transcriptText: String {
        liveTranscription.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasTranscript: Bool {
        !transcriptText.isEmpty
    }

    private var surfaceWidth: CGFloat {
        guard hasTranscript else { return surfaceHeight }

        let font = NSFont.systemFont(ofSize: 17, weight: .medium)
        let textWidth = (transcriptText as NSString).size(withAttributes: [.font: font]).width
        return min(maxSurfaceWidth, max(158, textWidth + 112))
    }

    private var targetTextWidth: CGFloat {
        max(0, surfaceWidth - (horizontalPadding * 2 + waveformWidth + contentSpacing))
    }

    @ViewBuilder
    var body: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                liquidGlassSurface
            } else {
                fallbackSurface
            }
        }
        .frame(width: maxSurfaceWidth + shadowMargin * 2, height: surfaceHeight + shadowMargin * 2)
        .animation(surfaceMorphAnimation, value: surfaceWidth)
        .animation(surfaceMorphAnimation, value: hasTranscript)
    }

    @available(macOS 26.0, *)
    private var liquidGlassSurface: some View {
        GlassEffectContainer {
            if presentation.isVisible {
                surfaceContent
                    .glassEffect(.regular, in: Capsule())
                    .glassEffectTransition(.materialize)
            }
        }
        .frame(width: maxSurfaceWidth, height: surfaceHeight)
    }

    private var fallbackSurface: some View {
        ZStack {
            if presentation.isVisible {
                surfaceContent
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(
                        color: .black.opacity(colorScheme == .light ? 0.08 : 0.24),
                        radius: 14,
                        x: 0,
                        y: 5
                    )
                    .transition(.scale(scale: 0.90).combined(with: .opacity))
            }
        }
        .frame(width: maxSurfaceWidth, height: surfaceHeight)
    }

    private var surfaceContent: some View {
        HStack(spacing: hasTranscript ? contentSpacing : 0) {
            RecordingWaveform(
                visualization: recording.inputVisualization,
                isRecording: recording.isRecording
            )
            .frame(width: hasTranscript ? waveformWidth : compactWaveformWidth, height: 32)

            if hasTranscript {
                AnimatedTranscriptText(text: transcriptText)
                    .frame(width: targetTextWidth, alignment: .leading)
                    .transaction { $0.animation = nil }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, hasTranscript ? horizontalPadding : 0)
        .frame(width: surfaceWidth, height: surfaceHeight)
    }
}

@MainActor
final class TranscriptionOverlayPresentation: ObservableObject {
    @Published var isVisible = false

    func reset() {
        isVisible = false
    }
}

struct TranscriptRevealSegment: Equatable, Sendable {
    let id: Int
    let text: String
    let appearedAt: TimeInterval?
}

struct TranscriptRevealState: Equatable, Sendable {
    static let characterDuration: TimeInterval = 0.20
    static let staggerStep: TimeInterval = 0.018
    static let maxStagger: TimeInterval = 0.08
    static var settleDuration: TimeInterval { characterDuration + maxStagger }
    private static let settleEpsilon: TimeInterval = 1e-9

    private(set) var segments: [TranscriptRevealSegment] = []
    private var nextSegmentID = 1

    var fullText: String {
        segments.map(\.text).joined()
    }

    mutating func reset() {
        segments.removeAll()
    }

    mutating func update(to newText: String, at now: TimeInterval) {
        guard !newText.isEmpty else {
            reset()
            return
        }

        let currentText = fullText
        if currentText == newText {
            pruneSettled(at: now)
            return
        }

        let oldChars = Array(currentText)
        let newChars = Array(newText)
        var commonCount = 0
        let limit = min(oldChars.count, newChars.count)
        while commonCount < limit, oldChars[commonCount] == newChars[commonCount] {
            commonCount += 1
        }

        var updatedSegments: [TranscriptRevealSegment] = []
        var remainingPrefix = commonCount

        for segment in segments where remainingPrefix > 0 {
            let segmentLength = segment.text.count
            if segmentLength <= remainingPrefix {
                updatedSegments.append(segment)
                remainingPrefix -= segmentLength
            } else {
                let kept = String(segment.text.prefix(remainingPrefix))
                updatedSegments.append(
                    TranscriptRevealSegment(
                        id: segment.id,
                        text: kept,
                        appearedAt: segment.appearedAt
                    )
                )
                remainingPrefix = 0
            }
        }

        if commonCount < newChars.count {
            let addedText = String(newChars[commonCount...])
            updatedSegments.append(
                TranscriptRevealSegment(
                    id: nextSegmentID,
                    text: addedText,
                    appearedAt: now
                )
            )
            nextSegmentID += 1
        }

        segments = updatedSegments
        pruneSettled(at: now)
    }

    mutating func pruneSettled(at now: TimeInterval) {
        guard !segments.isEmpty else { return }

        var normalized: [TranscriptRevealSegment] = []
        var stablePrefix = ""

        for segment in segments {
            let isSettled: Bool
            if let appearedAt = segment.appearedAt {
                isSettled = (now - appearedAt) >= Self.settleDuration - Self.settleEpsilon
            } else {
                isSettled = true
            }

            if isSettled && normalized.isEmpty {
                stablePrefix.append(segment.text)
            } else if isSettled {
                normalized.append(
                    TranscriptRevealSegment(id: segment.id, text: segment.text, appearedAt: nil)
                )
            } else {
                if !stablePrefix.isEmpty {
                    normalized.append(
                        TranscriptRevealSegment(id: 0, text: stablePrefix, appearedAt: nil)
                    )
                    stablePrefix = ""
                }
                normalized.append(segment)
            }
        }

        if !stablePrefix.isEmpty {
            normalized.insert(
                TranscriptRevealSegment(id: 0, text: stablePrefix, appearedAt: nil),
                at: 0
            )
        }

        segments = normalized
    }

    func hasActiveReveal(at now: TimeInterval) -> Bool {
        segments.contains { segment in
            guard let appearedAt = segment.appearedAt else { return false }
            return (now - appearedAt) < Self.settleDuration - Self.settleEpsilon
        }
    }

    func nextSettleDelay(from now: TimeInterval) -> TimeInterval? {
        var maxRemaining: TimeInterval = 0
        for segment in segments {
            guard let appearedAt = segment.appearedAt else { continue }
            let remaining = Self.settleDuration - (now - appearedAt)
            if remaining > maxRemaining {
                maxRemaining = remaining
            }
        }
        return maxRemaining > Self.settleEpsilon ? maxRemaining : nil
    }
}

private struct AnimatedTranscriptText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealState = TranscriptRevealState()
    @State private var isAnimating = false
    @State private var settleTask: Task<Void, Never>?

    var body: some View {
        if #available(macOS 15.0, *) {
            TimelineView(.animation(paused: !isAnimating)) { timeline in
                let _ = timeline.date
                renderedText
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .textRenderer(
                        TranscriptAppendRenderer(
                            now: ProcessInfo.processInfo.systemUptime,
                            reduceMotion: reduceMotion
                        )
                    )
            }
            .onAppear {
                syncReveal(with: text)
            }
            .onChange(of: text) { _, newText in
                syncReveal(with: newText)
            }
            .onDisappear {
                settleTask?.cancel()
                settleTask = nil
                revealState.reset()
                isAnimating = false
            }
        } else {
            Text(verbatim: text)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.head)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.18), value: text)
        }
    }

    @available(macOS 15.0, *)
    private var renderedText: Text {
        if reduceMotion {
            return Text(verbatim: text)
        }

        guard let first = revealState.segments.first else {
            return Text(verbatim: "")
        }

        return revealState.segments.dropFirst().reduce(styledSegment(first)) { partial, segment in
            partial + styledSegment(segment)
        }
    }

    @available(macOS 15.0, *)
    private func styledSegment(_ segment: TranscriptRevealSegment) -> Text {
        let piece = Text(verbatim: segment.text)
        guard let appearedAt = segment.appearedAt else {
            return piece
        }
        return piece.customAttribute(
            TranscriptRevealAttribute(segmentID: segment.id, appearedAt: appearedAt)
        )
    }

    private func syncReveal(with newText: String) {
        settleTask?.cancel()
        settleTask = nil

        let now = ProcessInfo.processInfo.systemUptime
        revealState.update(to: newText, at: now)
        isAnimating = !reduceMotion && revealState.hasActiveReveal(at: now)

        guard isAnimating, let delay = revealState.nextSettleDelay(from: now) else {
            return
        }

        let waitNanoseconds = UInt64((delay + 0.03) * 1_000_000_000)
        settleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: waitNanoseconds)
            guard !Task.isCancelled else { return }
            let settleNow = ProcessInfo.processInfo.systemUptime
            revealState.pruneSettled(at: settleNow)
            isAnimating = revealState.hasActiveReveal(at: settleNow)
            settleTask = nil
        }
    }
}

@available(macOS 15.0, *)
private struct TranscriptRevealAttribute: TextAttribute, Sendable {
    let segmentID: Int
    let appearedAt: TimeInterval
}

@available(macOS 15.0, *)
private struct TranscriptAppendRenderer: TextRenderer {
    let now: TimeInterval
    let reduceMotion: Bool

    var displayPadding: EdgeInsets {
        EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 6)
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var sliceIndexBySegment: [Int: Int] = [:]

        for line in layout {
            for run in line {
                guard let attribute = run[TranscriptRevealAttribute.self] else {
                    ctx.draw(run)
                    continue
                }

                let elapsed = max(0, now - attribute.appearedAt)
                if elapsed >= TranscriptRevealState.settleDuration {
                    ctx.draw(run)
                    continue
                }

                var sliceIndex = sliceIndexBySegment[attribute.segmentID, default: 0]
                for slice in run {
                    let delay = reduceMotion
                        ? 0
                        : min(Double(sliceIndex) * TranscriptRevealState.staggerStep, TranscriptRevealState.maxStagger)
                    let rawProgress = (elapsed - delay) / TranscriptRevealState.characterDuration
                    let progress = min(1, max(0, rawProgress))
                    let eased = 1 - pow(1 - progress, 3)

                    var glyphContext = ctx
                    glyphContext.opacity *= eased
                    if !reduceMotion {
                        let yOffset = 3.5 * (1 - eased)
                        if yOffset > 0.05 {
                            glyphContext.translateBy(x: 0, y: yOffset)
                        }
                        let blurRadius = 2.2 * (1 - eased)
                        if blurRadius > 0.05 {
                            glyphContext.addFilter(.blur(radius: blurRadius))
                        }
                    }
                    glyphContext.draw(slice)
                    sliceIndex += 1
                }
                sliceIndexBySegment[attribute.segmentID] = sliceIndex
            }
        }
    }
}

private struct RecordingWaveform: View {
    @ObservedObject var visualization: AudioInputVisualization
    let isRecording: Bool

    private let sourceBandCount = 9
    private let displayBarCount = 17
    private let centerBarIndex = 8
    private let barSpacing: CGFloat = 1.2
    private let barEnvelope: [CGFloat] = [0.42, 0.62, 1.0, 0.78, 0.92, 0.62, 1.0, 0.78, 0.42]

    private var displaySamples: [Double] {
        guard isRecording else {
            return Array(repeating: 0, count: displayBarCount)
        }

        let spectrum = visualization.snapshot.spectrum
        guard !spectrum.isEmpty else {
            return Array(repeating: 0, count: displayBarCount)
        }

        let inputCount = min(spectrum.count, sourceBandCount * 2)
        var result = [Double](repeating: 0, count: displayBarCount)
        for index in 0..<displayBarCount {
            let sourceIndex = min(sourceBandCount - 1, abs(index - centerBarIndex))
            result[index] = sample(
                spectrum,
                count: inputCount,
                at: sourceIndex,
                outputCount: sourceBandCount
            )
        }
        return result
    }

    var body: some View {
        let samples = displaySamples
        let activity = CGFloat(min(1, max(0, visualization.snapshot.level)))

        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: true) { context, size in
            let availableBarWidth = (size.width - CGFloat(displayBarCount - 1) * barSpacing) / CGFloat(displayBarCount)
            let barWidth = max(1.1, min(2.4, availableBarWidth))
            let cornerRadius = barWidth / 2
            var bars = Path()

            for index in samples.indices {
                let height = barHeight(
                    for: samples[index],
                    activity: activity,
                    at: index,
                    in: size
                )
                let x = CGFloat(index) * (barWidth + barSpacing)
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                bars.addRoundedRect(
                    in: rect,
                    cornerSize: CGSize(width: cornerRadius, height: cornerRadius)
                )
            }

            context.addFilter(.shadow(
                color: .black.opacity(isRecording ? 0.14 : 0.04),
                radius: 2,
                x: 0,
                y: 1
            ))
            context.fill(
                bars,
                with: .linearGradient(
                    Gradient(colors: waveformColors(activity: activity)),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )
        }
    }

    private func sample(_ values: [Double], count: Int, at index: Int, outputCount: Int) -> Double {
        guard count > 0 else { return 0 }
        guard count > 1, outputCount > 1 else { return min(1, max(0, values[0])) }

        let position = Double(index) / Double(outputCount - 1) * Double(count - 1)
        let lowerIndex = Int(position.rounded(.down))
        let upperIndex = min(count - 1, lowerIndex + 1)
        let fraction = position - Double(lowerIndex)
        let value = values[lowerIndex] * (1 - fraction) + values[upperIndex] * fraction
        return min(1, max(0, value))
    }

    private func barHeight(
        for sample: Double,
        activity: CGFloat,
        at index: Int,
        in size: CGSize
    ) -> CGFloat {
        let sourceIndex = min(sourceBandCount - 1, abs(index - centerBarIndex))
        let envelope = sourceIndex < barEnvelope.count ? barEnvelope[sourceIndex] : 0.72
        let shapedSample = pow(CGFloat(min(1, max(0, sample))), 0.38)
        let quietFloor = isRecording ? size.height * 0.14 : size.height * 0.07
        let activeHeight = shapedSample * size.height * 1.32 * envelope * (0.73 + activity * 0.44)
        return min(size.height, max(quietFloor, activeHeight))
    }

    private func waveformColors(activity: CGFloat) -> [Color] {
        let intensity = Double(activity)
        return [
            Color.recordingAccent.opacity(isRecording ? 0.86 + intensity * 0.12 : 0.28),
            Color.recordingAccentHighlight.opacity(isRecording ? 0.68 + intensity * 0.22 : 0.18)
        ]
    }
}
