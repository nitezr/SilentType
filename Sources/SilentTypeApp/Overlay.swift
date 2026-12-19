import AppKit
import Combine
import SilentKit
import SwiftUI

/// A small pill at the bottom of the screen showing what SilentType is doing. It never takes
/// focus, so the text still goes to the app you were typing in.
@MainActor
final class Overlay {
    private let panel: NSPanel
    private var watcher: AnyCancellable?

    init(engine: DictationEngine) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 150),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: OverlayView(engine: engine))

        watcher = engine.$phase.receive(on: RunLoop.main).sink { [weak self] phase in
            guard let self else { return }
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
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 16))
    }
}

struct OverlayView: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        PillView(style: engine.settings.pillStyle, state: state)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 12)
            .animation(.easeOut(duration: 0.15), value: engine.phase)
    }

    private var state: PillState {
        let silent = engine.settings.inputMode == .silent
        var label: String?
        switch engine.phase {
        case .listening:
            if silent { label = "Mouth your words…" }
            else if !engine.draft.isEmpty { label = engine.draft }
            else if engine.handsFree { label = "Hands-free · tap \(engine.settings.dictationKeyLabel) to finish" }
        case .typed(let text): label = engine.cleanupNote ?? text
        case .problem(let why): label = why
        default: break
        }
        return PillState(phase: engine.phase, level: engine.level, label: label, mouth: engine.mouth,
                         watchingLips: silent || engine.settings.learnLips, faceVisible: engine.faceVisible,
                         silent: silent, warned: engine.cleanupNote != nil,
                         handsFree: engine.handsFree, keyLabel: engine.settings.dictationKeyLabel)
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
    var warned: Bool
    var handsFree: Bool
    var keyLabel: String

    var listening: Bool { phase == .listening }
    var busy: Bool { phase == .transcribing || phase == .polishing }
}

struct PillView: View {
    let style: PillStyle
    let state: PillState

    var body: some View {
        switch style {
        case .camera: cameraCard
        case .classic: classic
        case .compact: compact
        case .dot: dot
        }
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
        }
        .padding(.horizontal, 14)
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
        return ZStack {
            Circle().fill(colour.opacity(0.28)).frame(width: 22 * pulse, height: 22 * pulse)
            Circle().fill(colour).frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
        }
        .frame(width: 44, height: 44)
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        .animation(.easeOut(duration: 0.08), value: state.level)
    }

    // MARK: Camera

    private var cameraCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06))
                if let mouth = state.mouth {
                    Image(decorative: mouth, scale: 1).resizable().interpolation(.medium)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    Image(systemName: state.watchingLips ? "camera.fill" : "video.slash.fill")
                        .font(.system(size: 22)).foregroundStyle(.white.opacity(0.35))
                }
            }
            .frame(width: 88, height: 88)
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(state.listening && state.watchingLips ? (state.faceVisible ? Theme.green : Theme.amber) : .white.opacity(0.12),
                              lineWidth: 2))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    symbol(meterWidth: 3)
                    Text(headline).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                Text(state.label ?? subline)
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2).truncationMode(state.listening ? .head : .tail)
                    .frame(width: 230, alignment: .leading)
                if state.listening && state.watchingLips {
                    HStack(spacing: 5) {
                        Circle().fill(state.faceVisible ? Theme.green : Theme.amber).frame(width: 6, height: 6)
                        Text(state.faceVisible ? "Camera on · lips in view" : "Camera on · can't see your lips")
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
        }
        .padding(12)
        .modifier(PillChrome(shape: RoundedRectangle(cornerRadius: 22)))
    }

    private var headline: String {
        switch state.phase {
        case .listening: return state.silent ? "Reading your lips" : (state.handsFree ? "Listening · hands-free" : "Listening")
        case .transcribing: return "Writing it down"
        case .polishing: return "Tidying up"
        case .typed: return state.warned ? "Typed without cleanup" : "Typed"
        case .problem: return "Something's wrong"
        case .idle: return ""
        }
    }

    private var subline: String {
        switch state.phase {
        case .listening: return state.handsFree ? "Tap \(state.keyLabel) to finish." : "Let go of \(state.keyLabel) to finish."
        default: return ""
        }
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

    private var faceDot: some View {
        Circle().fill(state.faceVisible ? Theme.green : Theme.amber).frame(width: 6, height: 6)
            .help(state.faceVisible ? "Lips visible" : "Can't see your lips")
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
