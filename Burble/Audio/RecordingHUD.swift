import AppKit
import Observation
import SwiftUI

/// The user's answer when prompt mode offers Faithful vs. Enhanced.
enum PromptPick: Equatable {
    case faithful, enhanced, cancelled
}

/// The user's answer when a prompt is dictated in Figma.
enum FigmaDecision: Equatable {
    case run, paste, cancel, retry
}

@MainActor
@Observable
final class HUDModel {
    enum Mode: Equatable {
        case recording, locked, processing
        /// A short notice, e.g. "No words recognized".
        case message(String, symbol: String)
        /// Prompt mode: an Enhanced version is available. Pastes Faithful when the countdown ends.
        case choice(summary: String, secondsLeft: Int, totalSeconds: Int)
        /// Prompt mode: both versions side by side.
        case compare(faithful: String, enhanced: String, summary: String)
        /// Prompt mode in Figma: build it with FigmaClaud, or paste the prompt?
        case figmaConfirm
        /// A cancellable step in progress, e.g. "Checking your selection…".
        case working(String)
        /// Something needs fixing first, e.g. no frame selected. Offers Try again.
        case figmaWarning(title: String, detail: String)
        /// The read-only check passed: approve the plan before anything is written.
        case figmaPlan(frameName: String, plan: String)
        /// A Build running in the background.
        case buildProgress(frameName: String, step: String, steps: Int, startedAt: Date)
    }
    var mode: Mode = .recording
    var level: Float = 0
    /// Prompt mode gets its own icon and wording.
    var isPromptMode = false
    /// Build (Figma) gets a hammer while recording.
    var isBuildMode = false
    /// Called when the ✕ button is clicked.
    @ObservationIgnored var onCancel: (() -> Void)?
    /// Called when Faithful or Enhanced is clicked.
    @ObservationIgnored var onPick: ((PromptPick) -> Void)?
    /// Called when "Compare" is clicked.
    @ObservationIgnored var onExpand: (() -> Void)?
    /// Called when Run in Figma / Build / Paste instead / Try again is clicked.
    @ObservationIgnored var onFigmaDecision: ((FigmaDecision) -> Void)?
    /// Build progress bar buttons.
    @ObservationIgnored var onStopBuild: (() -> Void)?
    @ObservationIgnored var onHideBuild: (() -> Void)?

    static func size(for mode: Mode) -> NSSize {
        switch mode {
        case .choice: return NSSize(width: 500, height: 56)
        case .figmaConfirm: return NSSize(width: 470, height: 56)
        case .working: return NSSize(width: 300, height: 44)
        case .figmaWarning: return NSSize(width: 560, height: 64)
        case .figmaPlan: return NSSize(width: 600, height: 300)
        case .buildProgress: return NSSize(width: 420, height: 62)
        case .compare: return NSSize(width: 840, height: 460)
        default: return NSSize(width: 210, height: 44)
        }
    }
}

/// A floating panel near the bottom of the screen that shows Burble is
/// listening (and, in prompt mode, offers Faithful vs. Enhanced). It never takes
/// keyboard focus, so typing and pasting still go to your app, but its buttons
/// can be clicked.
@MainActor
final class RecordingHUD {
    let model = HUDModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    /// Shown whenever nothing else is (e.g. Build progress). Dictation and messages
    /// take over temporarily, and it comes back when they're done.
    var background: HUDModel.Mode? {
        didSet { refreshBackground() }
    }

    private var showingBackground: Bool {
        guard panel?.isVisible == true else { return false }
        if case .buildProgress = model.mode { return true }
        return false
    }

    private func refreshBackground() {
        guard let background else {
            if showingBackground { panel?.orderOut(nil) }
            return
        }
        if showingBackground {
            model.mode = background            // update in place, no flicker
        } else if panel?.isVisible != true {
            show(mode: background)
        }
    }

    func show(mode: HUDModel.Mode) {
        hideWork?.cancel()
        hideWork = nil
        switch mode {
        case .recording, .locked, .processing, .message: model.level = 0
        case .choice, .compare, .figmaConfirm, .working, .figmaWarning, .figmaPlan, .buildProgress: break
        }
        model.mode = mode
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setContentSize(HUDModel.size(for: mode))
        position(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        if let background {
            show(mode: background)
        } else {
            panel?.orderOut(nil)
        }
    }

    /// Shows a short message, then hides itself.
    func flash(_ message: String, symbol: String = "exclamationmark.circle.fill", seconds: Double = 2.2) {
        show(mode: .message(message, symbol: symbol))
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hide() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = HUDPanel(contentRect: NSRect(origin: .zero, size: HUDModel.size(for: .recording)),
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

/// Lets buttons respond to the first click even though the panel is never active.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct HUDView: View {
    let model: HUDModel

    var body: some View {
        let size = HUDModel.size(for: model.mode)
        Group {
            switch model.mode {
            case let .compare(faithful, enhanced, summary):
                CompareView(model: model, faithful: faithful, enhanced: enhanced, summary: summary)
            case let .choice(summary, secondsLeft, total):
                ChoiceBar(model: model, summary: summary, secondsLeft: secondsLeft, totalSeconds: total)
            case .figmaConfirm:
                FigmaConfirmBar(model: model)
            case let .figmaWarning(title, detail):
                FigmaWarningBar(model: model, title: title, detail: detail)
            case let .figmaPlan(frameName, plan):
                FigmaPlanCard(model: model, frameName: frameName, plan: plan)
            case let .buildProgress(frameName, step, steps, startedAt):
                BuildProgressBar(model: model, frameName: frameName, step: step, steps: steps, startedAt: startedAt)
            default:
                StatusPill(model: model)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: isCompare ? 18 : size.height / 2,
                                                           style: .continuous))
    }

    private var isCompare: Bool {
        switch model.mode {
        case .compare, .figmaPlan: return true
        default: return false
        }
    }
}

private struct CancelButton: View {
    let model: HUDModel
    var help = "Cancel dictation (nothing is pasted)"

    var body: some View {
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
        .help(help)
        .accessibilityLabel("Cancel")
    }
}

private struct StatusPill: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 10) {
            switch model.mode {
            case .recording, .locked:
                Image(systemName: model.mode == .locked ? "lock.fill"
                      : (model.isBuildMode ? "hammer.fill" : (model.isPromptMode ? "sparkles" : "mic.fill")))
                    .foregroundStyle(model.isPromptMode ? Color.purple : Color.red)
                LevelMeter(level: model.level)
            case .processing:
                ProgressView().controlSize(.small)
                Text(model.isPromptMode ? "Writing prompt" : "Transcribing").font(.callout)
            case let .message(text, symbol):
                Image(systemName: symbol).foregroundStyle(.orange)
                Text(text).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
            case let .working(text):
                ProgressView().controlSize(.small)
                Text(text).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
            case .choice, .compare, .figmaConfirm, .figmaWarning, .figmaPlan, .buildProgress:
                EmptyView()
            }
            Spacer(minLength: 4)
            CancelButton(model: model)
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
    }
}

/// "Enhanced version available" with Faithful / Enhanced / Compare and a countdown.
private struct ChoiceBar: View {
    let model: HUDModel
    let summary: String
    let secondsLeft: Int
    let totalSeconds: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 1) {
                Text("Enhanced version available").font(.callout.weight(.medium))
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button("Faithful") { model.onPick?(.faithful) }
                .help("Paste only what you said (⌥1)")
            Button("Enhanced") { model.onPick?(.enhanced) }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .help("Paste the improved version (⌥2)")
            Button {
                model.onExpand?()
            } label: {
                Image(systemName: "rectangle.split.2x1")
            }
            .help("Compare side by side (⌥Space)")
            CountdownRing(secondsLeft: secondsLeft, totalSeconds: totalSeconds)
                .help("Faithful is pasted in \(secondsLeft) s")
            CancelButton(model: model, help: "Cancel (nothing is pasted)")
        }
        .controlSize(.small)
        .padding(.leading, 18)
        .padding(.trailing, 12)
    }
}

/// "Run this in Figma?" after a prompt is dictated with Figma in front.
private struct FigmaConfirmBar: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hammer.fill").foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 1) {
                Text("Build this in Figma?").font(.callout.weight(.medium))
                Text("Build · Claude Code on your Max plan").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button("Paste instead") { model.onFigmaDecision?(.paste) }
                .help("Paste the prompt as text (⌥P)")
            Button("Run in Figma") { model.onFigmaDecision?(.run) }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .help("Build it in the open Figma file (⌥Return)")
            CancelButton(model: model, help: "Cancel (nothing is pasted or built)")
        }
        .controlSize(.small)
        .padding(.leading, 18)
        .padding(.trailing, 12)
    }
}

/// Something must be fixed before building, e.g. select a frame.
private struct FigmaWarningBar: View {
    let model: HUDModel
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            Button("Paste instead") { model.onFigmaDecision?(.paste) }
                .help("Paste the prompt as text (⌥P)")
            Button("Try again") { model.onFigmaDecision?(.retry) }
                .buttonStyle(.borderedProminent)
                .help("Check the selection again (⌥Return)")
            CancelButton(model: model, help: "Cancel (nothing is pasted or built)")
        }
        .controlSize(.small)
        .padding(.leading, 18)
        .padding(.trailing, 12)
    }
}

/// The plan for the selected frame. Nothing is written until "Build in this frame" is clicked.
private struct FigmaPlanCard: View {
    let model: HUDModel
    let frameName: String
    let plan: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hammer.fill").foregroundStyle(.purple)
                Text("Build in “\(frameName.isEmpty ? "selected frame" : frameName)”?").font(.headline).lineLimit(1)
                Spacer()
                CancelButton(model: model, help: "Cancel (nothing is built)")
            }
            Text("Claude will build only inside this frame. Everything outside it stays as it is.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(plan.isEmpty ? "No plan was returned." : plan)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack {
                Spacer()
                Button("Paste prompt instead") { model.onFigmaDecision?(.paste) }
                    .help("Paste the prompt as text (⌥P)")
                Button("Build in this frame") { model.onFigmaDecision?(.run) }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .help("Start building (⌥Return)")
            }
            .controlSize(.large)
        }
        .padding(16)
    }
}

/// Shown while a Build runs: step, step count, elapsed time and an animated bar.
private struct BuildProgressBar: View {
    let model: HUDModel
    let frameName: String
    let step: String
    let steps: Int
    let startedAt: Date

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "hammer.fill")
                    .foregroundStyle(.purple)
                    .symbolEffect(.pulse, options: .repeating)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Building in “\(frameName.isEmpty ? "selected frame" : frameName)”")
                        .font(.callout.weight(.medium)).lineLimit(1)
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text("\(step) · step \(steps) · \(Self.elapsed(from: startedAt, to: context.date))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Button("Stop") { model.onStopBuild?() }
                    .controlSize(.small)
                    .help("Stop the build (what's already built stays; undo with version history)")
                Button {
                    model.onHideBuild?()
                } label: {
                    Image(systemName: "chevron.down.circle.fill")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Hide this bar (progress stays in the menu bar)")
            }
            ProgressView()
                .progressViewStyle(.linear)
                .tint(.purple)
                .controlSize(.small)
        }
        .padding(.horizontal, 18)
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct CountdownRing: View {
    let secondsLeft: Int
    let totalSeconds: Int

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: totalSeconds > 0 ? CGFloat(secondsLeft) / CGFloat(totalSeconds) : 0)
                .stroke(Color.purple, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: secondsLeft)
            Text("\(secondsLeft)").font(.system(size: 10, weight: .semibold).monospacedDigit())
        }
        .frame(width: 22, height: 22)
    }
}

/// Faithful and Enhanced side by side. Nothing is pasted until one is chosen.
private struct CompareView: View {
    let model: HUDModel
    let faithful: String
    let enhanced: String
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("Choose a prompt").font(.headline)
                Spacer()
                CancelButton(model: model, help: "Cancel (nothing is pasted)")
            }
            HStack(alignment: .top, spacing: 14) {
                PromptColumn(title: "Faithful", subtitle: "Only what you said", text: faithful,
                             shortcut: "⌥1", prominent: false) { model.onPick?(.faithful) }
                PromptColumn(title: "Enhanced", subtitle: summary, text: enhanced,
                             shortcut: "⌥2", prominent: true) { model.onPick?(.enhanced) }
            }
            Text("Nothing is pasted until you choose. ✕ cancels.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
    }
}

private struct PromptColumn: View {
    let title: String
    let subtitle: String
    let text: String
    let shortcut: String
    let prominent: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Group {
                if prominent {
                    Button(action: action) { label }.buttonStyle(.borderedProminent).tint(.purple)
                } else {
                    Button(action: action) { label }.buttonStyle(.bordered)
                }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
    }

    private var label: some View {
        HStack {
            Text("Use \(title)")
            Text(shortcut).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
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
