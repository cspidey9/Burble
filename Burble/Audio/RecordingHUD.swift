import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class HUDModel {
    enum Mode: Equatable {
        case recording, locked, processing
        /// A short notice, e.g. "No words recognized".
        case message(String, symbol: String)
    }
    var mode: Mode = .recording
    var level: Float = 0
    /// Prompt mode gets its own icon and wording.
    var isPromptMode = false
    /// Called when the ✕ button is clicked.
    @ObservationIgnored var onCancel: (() -> Void)?
}

/// A small floating pill near the bottom of the screen that shows Burble is
/// listening. It never takes keyboard focus, so typing and pasting still go
/// to your app, but its ✕ button can be clicked to cancel.
@MainActor
final class RecordingHUD {
    static let size = NSSize(width: 210, height: 44)

    let model = HUDModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(mode: HUDModel.Mode) {
        hideWork?.cancel()
        hideWork = nil
        model.mode = mode
        model.level = 0
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
    }

    /// Shows a short message, then hides itself.
    func flash(_ message: String, symbol: String = "exclamationmark.circle.fill", seconds: Double = 2.2) {
        show(mode: .message(message, symbol: symbol))
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.panel?.orderOut(nil) }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = HUDPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = FirstClickHostingView(rootView: HUDView(model: model))
        return panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 60))
    }
}

/// Never becomes the key or main window, so clicking it doesn't take focus
/// away from the app you're dictating into.
private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the ✕ respond to the first click even though the panel is never active.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct HUDView: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 10) {
            switch model.mode {
            case .recording, .locked:
                Image(systemName: model.mode == .locked ? "lock.fill" : (model.isPromptMode ? "sparkles" : "mic.fill"))
                    .foregroundStyle(model.isPromptMode ? Color.purple : Color.red)
                LevelMeter(level: model.level)
            case .processing:
                ProgressView().controlSize(.small)
                Text(model.isPromptMode ? "Writing prompt" : "Transcribing").font(.callout)
            case let .message(text, symbol):
                Image(systemName: symbol).foregroundStyle(.orange)
                Text(text).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Button {
                model.onCancel?()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Cancel dictation (nothing is pasted)")
            .accessibilityLabel("Cancel dictation")
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(width: RecordingHUD.size.width, height: RecordingHUD.size.height)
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
