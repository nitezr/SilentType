import AppKit
import Combine
import LipReader
import SilentKit
import SwiftUI

/// A small pill at the bottom of the screen showing what SilentType is doing. It never takes
/// focus, so the text still goes to the app you were typing in.
@MainActor
final class Overlay {
    private let panel: NSPanel
    private let engine: DictationEngine
    private var watcher: AnyCancellable?

    init(engine: DictationEngine) {
        self.engine = engine
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 150),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = ClickThroughHostingView(rootView: OverlayView(engine: engine))

        watcher = engine.$phase.receive(on: RunLoop.main).sink { [weak self] phase in
            guard let self else { return }
            // Clicks reach the pill only while it has buttons (listening, or a problem). The
            // panel is clear around the pill, and macOS passes clicks on clear pixels through.
            switch phase {
            case .listening, .problem: self.panel.ignoresMouseEvents = false
            default: self.panel.ignoresMouseEvents = true
            }
            if phase == .idle || (!engine.settings.showPreview && phase != .listening) {
                self.panel.orderOut(nil)
            } else {
                self.place()
                self.panel.orderFrontRegardless()
            }
        }
    }

    private func place() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        // The panel is taller than the pill; the pill hugs the edge it's placed against.
        let y = engine.settings.pillPosition == .top ? visible.maxY - size.height : visible.minY
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: y))
    }
}

/// Takes the first click, so a pill button works without first making the panel key, and the
/// app you're typing in keeps focus.
final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct OverlayView: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        let top = engine.settings.pillPosition == .top
        PillView(style: engine.settings.pillStyle, state: state,
                 actions: PillActions(cancel: engine.pillCancel, finish: engine.pillFinish,
                                      problem: engine.problemAction.map { a in (a.label, engine.pillAction) }))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: top ? .top : .bottom)
            .padding(top ? .top : .bottom, top ? 8 : 6)
            .animation(.easeOut(duration: 0.15), value: engine.phase)
    }

    private var state: PillState {
        let silent = engine.settings.inputMode == .silent
        var label: String?
        switch engine.phase {
        case .listening:
            if !engine.draft.isEmpty { label = engine.draft }
            else if silent { label = engine.cutOff?.shortAdvice ?? "Mouth your words…" }
            else if engine.activeLanguage != engine.settings.primaryLanguage { label = "Listening in \(Languages.name(engine.activeLanguage))\u{2026}" }
            else if let p = engine.activePrompt { label = engine.handsFree ? "\(p.name) · tap \(engine.finishKeyLabel) to finish" : p.name }
            else if engine.handsFree { label = "Hands-free · tap \(engine.finishKeyLabel) to finish" }
        case .typed(let text): label = engine.cleanupNote ?? text
        case .problem(let why): label = why
        default: break
        }
        return PillState(phase: engine.phase, level: engine.level, label: label, mouth: engine.mouth,
                         watchingLips: silent || engine.settings.learnLips, faceVisible: engine.faceVisible,
                         silent: silent, mode: engine.settings.inputMode, warned: engine.cleanupNote != nil,
                         handsFree: engine.handsFree, keyLabel: engine.finishKeyLabel, cutOff: engine.cutOff)
    }
}

/// Everything a pill needs to draw itself, so Settings can show the styles with sample values.
struct PillState {
    var phase: DictationEngine.Phase
    var level: Float
    var label: String?
    var mouth: CGImage?
    var watchingLips: Bool
    var faceVisible: Bool
    var silent: Bool
    var mode: InputMode = .voice
    var warned: Bool
    var handsFree: Bool
    var keyLabel: String
    var cutOff: MouthCrop.CutOff?

    var lipsInView: Bool { faceVisible && cutOff == nil }
    var lipsHelp: String { cutOff?.advice ?? (faceVisible ? "Lips in view" : "Can't see your lips") }

    var listening: Bool { phase == .listening }
    var busy: Bool { phase == .transcribing || phase == .polishing }
}

extension MouthCrop.CutOff {
    /// Fits on the pill's one line.
    var shortAdvice: String {
        switch self {
        case .bottom: return "Tilt the screen towards you a little"
        case .elsewhere: return "Move to the middle of the picture"
        }
    }

    var advice: String {
        switch self {
        case .bottom: return "Your chin is out of the picture. Tilt the screen towards you a little."
        case .elsewhere: return "Your mouth is at the edge of the picture. Move to the middle."
        }
    }
}

/// What the pill's buttons do. Previews in Settings pass none, so they draw no buttons.
struct PillActions {
    var cancel: () -> Void
    var finish: () -> Void
    var problem: (label: String, run: () -> Void)?
}

struct PillView: View {
    let style: PillStyle
    let state: PillState
    var actions: PillActions?
    @State private var hovering = false

    var body: some View {
        Group {
            if case .problem(let why) = state.phase, actions != nil || style != .dot {
                problemCard(why)
            } else {
                switch style {
                case .camera: cameraPill(words: true)
                case .cameraOnly: cameraPill(words: false)
                case .classic: classic
                case .compact: compact
                case .dot: dot
                }
            }
        }
        .onHover { hovering = $0 }
    }

    // MARK: Buttons

    /// ✕ and ✓ while listening. On the small styles they show only while the mouse is over the pill.
    @ViewBuilder private func controls(always: Bool) -> some View {
        if let actions, state.listening, always || hovering {
            HStack(spacing: 4) {
                PillButton(symbol: "xmark", help: "Cancel (Esc)", tint: .white.opacity(0.75), run: actions.cancel)
                PillButton(symbol: "checkmark", help: "Finish and type", tint: Theme.green, run: actions.finish)
            }
            .transition(.opacity)
        }
    }

    /// A problem: up to two lines, and one button when there's something to fix.
    private func problemCard(_ why: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.amber)
            Text(why)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300, alignment: .leading)
            if let problem = actions?.problem {
                Button(problem.label, action: problem.run)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.9)))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .modifier(PillChrome(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
    }

    // MARK: Classic

    private var classic: some View {
        HStack(spacing: 10) {
            symbol(meterWidth: 3)
            if let text = state.label {
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(state.listening ? .head : .tail)
                    .frame(maxWidth: 300, alignment: .leading)
            }
            if state.listening && state.watchingLips { faceDot }
            controls(always: true)
        }
        .padding(.leading, 14).padding(.trailing, actions != nil && state.listening ? 6 : 14)
        .frame(height: 36)
        .modifier(PillChrome(shape: Capsule()))
    }

    // MARK: Compact

    @ViewBuilder private var compact: some View {
        if case .problem(let why) = state.phase {
            Text(why).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 26).modifier(PillChrome(shape: Capsule()))
        } else {
            HStack(spacing: 7) {
                symbol(meterWidth: 2.5).scaleEffect(0.8)
                if state.listening && state.watchingLips { faceDot }
                modeName
                controls(always: false).scaleEffect(0.85)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .modifier(PillChrome(shape: Capsule()))
        }
    }

    // MARK: Dot

    private var dot: some View {
        let colour: Color = {
            switch state.phase {
            case .listening: return Theme.pink
            case .transcribing, .polishing: return Theme.violet
            case .typed: return state.warned ? Theme.amber : Theme.green
            case .problem: return Theme.amber
            case .idle: return .clear
            }
        }()
        let pulse = state.listening ? 1 + CGFloat(state.level) * 0.9 : 1
        return HStack(spacing: 2) {
            ZStack {
                Circle().fill(colour.opacity(0.28)).frame(width: 22 * pulse, height: 22 * pulse)
                Circle().fill(colour).frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
            }
            .frame(width: 44, height: 44)
            if actions != nil && state.listening && hovering {
                controls(always: false).padding(5).background(Capsule().fill(.black.opacity(0.82)))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        .animation(.easeOut(duration: 0.08), value: state.level)
    }

    // MARK: Camera

    /// A round face picture at the front of the pill. Its ring is green while your lips are in
    /// view and amber when they aren't, or are cut off by the edge, so no extra words are needed.
    @ViewBuilder private func cameraPill(words: Bool) -> some View {
        HStack(spacing: 9) {
            if state.listening {
                mouthBubble
                symbol(meterWidth: 3)
            } else {
                symbol(meterWidth: 3)
            }
            if let text = state.label, words || !state.listening {
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(state.listening ? .head : .tail)
                    .frame(maxWidth: 300, alignment: .leading)
            }
            if !words { modeName }
            controls(always: words)
        }
        .padding(.leading, state.listening ? 5 : 14)
        .padding(.trailing, actions != nil && state.listening && (words || hovering) ? 6 : 14)
        .frame(height: 40)
        .modifier(PillChrome(shape: Capsule()))
    }

    private var mouthBubble: some View {
        ZStack {
            Circle().fill(.white.opacity(0.08))
            if let mouth = state.mouth {
                Image(decorative: mouth, scale: 1).resizable().interpolation(.medium).clipShape(Circle())
            } else {
                Image(systemName: "camera.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .frame(width: 30, height: 30)
        .overlay(Circle().strokeBorder(state.watchingLips ? (state.lipsInView ? Theme.green : Theme.amber) : .white.opacity(0.15), lineWidth: 2))
        .help(state.lipsHelp)
    }

    // MARK: Parts

    @ViewBuilder private func symbol(meterWidth: CGFloat) -> some View {
        switch state.phase {
        case .listening:
            if state.silent, let mouth = state.mouth {
                Image(decorative: mouth, scale: 1).resizable().frame(width: 26, height: 26).clipShape(Circle())
            } else {
                Waveform(level: state.level, barWidth: meterWidth)
            }
        case .transcribing, .polishing:
            ProgressView().controlSize(.small).tint(.white)
        case .typed:
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                .foregroundStyle(state.warned ? Theme.amber : Theme.green)
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.amber)
        case .idle:
            EmptyView()
        }
    }

    /// Names the mode on the styles without words, so you know whether it's listening or only watching.
    @ViewBuilder private var modeName: some View {
        if state.listening && state.mode != .voice {
            Text(state.mode.label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private var faceDot: some View {
        Circle().fill(state.lipsInView ? Theme.green : Theme.amber).frame(width: 6, height: 6)
            .help(state.lipsHelp)
    }
}

private struct PillChrome<S: InsettableShape>: ViewModifier {
    let shape: S
    func body(content: Content) -> some View {
        content
            .background(shape.fill(.black.opacity(0.82)))
            .overlay(shape.strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .fixedSize()
    }
}

/// Seven bars that follow your voice.
struct Waveform: View {
    let level: Float
    var barWidth: CGFloat = 3
    private let weights: [CGFloat] = [0.35, 0.6, 0.85, 1, 0.85, 0.6, 0.35]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(weights.indices, id: \.self) { i in
                Capsule().fill(Theme.accent)
                    .frame(width: barWidth, height: 4 + 16 * CGFloat(level) * weights[i])
            }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

/// A small round button in the pill.
private struct PillButton: View {
    let symbol: String
    let help: String
    let tint: Color
    let run: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.white.opacity(over ? 0.22 : 0.1)))
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(help)
    }
}
