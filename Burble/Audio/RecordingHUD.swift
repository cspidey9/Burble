import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class HUDModel {
    enum Mode { case recording, locked, processing }
    var mode: Mode = .recording
    var level: Float = 0
}

/// A small floating pill near the bottom of the screen that shows Burble is
/// listening. It never takes focus, so typing and pasting are unaffected.
@MainActor
final class RecordingHUD {
    let model = HUDModel()
    private var panel: NSPanel?

    func show(mode: HUDModel.Mode) {
        model.mode = mode
        model.level = 0
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 180, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 60))
    }
}

private struct HUDView: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 10) {
            switch model.mode {
            case .recording, .locked:
                Image(systemName: model.mode == .locked ? "lock.fill" : "mic.fill")
                    .foregroundStyle(.red)
                LevelMeter(level: model.level)
            case .processing:
                ProgressView().controlSize(.small)
                Text("Transcribing").font(.callout)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 180, height: 44)
        .background(.regularMaterial, in: Capsule())
    }
}

private struct LevelMeter: View {
    let level: Float
    private let bars = 7

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<bars, id: \.self) { index in
                Capsule()
                    .fill(.primary.opacity(0.8))
                    .frame(width: 4, height: height(for: index))
            }
        }
        .frame(height: 24)
        .animation(.easeOut(duration: 0.08), value: level)
    }

    private func height(for index: Int) -> CGFloat {
        // Speech RMS is usually 0.01–0.2; scale so normal speech fills the meter.
        let normalized = min(1, CGFloat(level) * 12)
        let centerWeight = 1 - abs(CGFloat(index) - CGFloat(bars - 1) / 2) / CGFloat(bars)
        return 4 + 20 * normalized * centerWeight
    }
}
