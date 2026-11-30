import AppKit
import SwiftUI

@MainActor
final class TranscriptionOverlayController {
    private let recording: RecordingStore
    private var panel: NSPanel?
    private var presentation: TranscriptionOverlayPresentation?
    private var displayRevision = 0

    // Leave room around the 560x60 glass surface for its soft floating shadow and glow.
    private let panelSize = NSSize(width: 640, height: 140)
    private let presentAnimation = Animation.smooth(duration: 0.22)
    private let dismissalAnimation = Animation.easeInOut(duration: 0.16)
    private let dismissalDuration: Duration = .milliseconds(180)

    init(recording: RecordingStore) {
        self.recording = recording
    }

    func show() {
        displayRevision += 1
        let revision = displayRevision

        let presentation: TranscriptionOverlayPresentation
        let panel: NSPanel
        if let existingPanel = self.panel, let existingPresentation = self.presentation {
            panel = existingPanel
            presentation = existingPresentation
            panel.orderOut(nil)
        } else {
            presentation = TranscriptionOverlayPresentation()
            panel = makePanel(presentation: presentation)
            self.panel = panel
            self.presentation = presentation
        }

        var resetTransaction = Transaction(animation: nil)
        resetTransaction.disablesAnimations = true
        withTransaction(resetTransaction) {
            presentation.reset()
        }
        positionPanel(panel)

        panel.orderFrontRegardless()

        DispatchQueue.main.async { [weak self, weak panel, weak presentation] in
            guard
                let self,
                let panel,
                let presentation,
                self.displayRevision == revision,
                self.panel === panel,
                self.presentation === presentation
            else {
                return
            }

            withAnimation(self.presentAnimation) {
                presentation.isVisible = true
            }
        }
    }

    func hide() {
        guard let panel, let presentation else { return }

        displayRevision += 1
        let revision = displayRevision

        withAnimation(dismissalAnimation) {
            presentation.isVisible = false
        }

        let dismissalDuration = dismissalDuration
        Task { [weak self, weak panel, weak presentation] in
            try? await Task.sleep(for: dismissalDuration)

            await MainActor.run {
                guard
                    let self,
                    let panel,
                    let presentation,
                    self.displayRevision == revision,
                    self.panel === panel,
                    self.presentation === presentation
                else {
                    return
                }

                panel.orderOut(nil)
                presentation.reset()
            }
        }
    }

    private func makePanel(presentation: TranscriptionOverlayPresentation) -> NSPanel {
        let hostingView = NSHostingView(
            rootView: TranscriptionOverlayView(
                recording: recording,
                liveTranscription: recording.liveTranscription,
                presentation: presentation
            )
            .frame(width: panelSize.width, height: panelSize.height)
        )
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: panelSize)

        let panel = OverlayPanel(
            contentRect: hostingView.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hostingView
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        return panel
    }

    private func positionPanel(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { screen in
            screen.frame.contains(NSEvent.mouseLocation)
        } ?? NSScreen.main

        guard let visibleFrame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let origin = NSPoint(
            x: visibleFrame.midX - size.width / 2,
            // Keep the surface centered at its original height above the visible bottom.
            y: visibleFrame.minY + 117 - size.height / 2
        )
        panel.setFrameOrigin(origin)
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Keep native Liquid Glass in its active optical state (lensing, specular rim,
    // and native shadow) while floating over another focused app without stealing focus.
    @objc var _hasActiveAppearance: Bool { true }
}
