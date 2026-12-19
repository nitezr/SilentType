import AppKit
import Combine
import SwiftUI

/// A small pill at the bottom of the screen showing what SilentType is doing. It never takes
/// focus, so the text still goes to the app you were typing in.
@MainActor
final class Overlay {
    private let panel: NSPanel
    private var watcher: AnyCancellable?

    init(engine: DictationEngine) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 72),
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
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 28))
    }
}

struct OverlayView: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        HStack(spacing: 10) {
            leading
            if let text = label {
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(engine.phase == .listening ? .head : .tail)
                    .frame(maxWidth: 300, alignment: .leading)
            }
            if engine.phase == .listening, engine.settings.inputMode != .voice || engine.settings.learnLips {
                Circle().fill(engine.faceVisible ? Theme.green : Theme.amber).frame(width: 6, height: 6)
                    .help(engine.faceVisible ? "Lips visible" : "Can't see your lips")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(.black.opacity(0.82)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .fixedSize()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: engine.phase)
    }

    @ViewBuilder private var leading: some View {
        switch engine.phase {
        case .listening:
            if engine.settings.inputMode == .silent, let mouth = engine.mouth {
                Image(decorative: mouth, scale: 1).resizable().frame(width: 26, height: 26).clipShape(Circle())
            } else {
                Waveform(level: engine.level)
            }
        case .transcribing, .polishing:
            ProgressView().controlSize(.small).tint(.white)
        case .typed:
            if engine.cleanupNote != nil {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.amber)
            } else {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.green)
            }
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.amber)
        case .idle:
            EmptyView()
        }
    }

    private var label: String? {
        switch engine.phase {
        case .listening:
            if engine.settings.inputMode == .silent { return "Mouth your words…" }
            if !engine.draft.isEmpty { return engine.draft }
            return engine.handsFree ? "Hands-free · tap \(engine.settings.dictationKeyLabel) to finish" : nil
        case .transcribing: return nil
        case .polishing: return nil
        case .typed(let text): return engine.cleanupNote ?? text
        case .problem(let why): return why
        case .idle: return nil
        }
    }
}

/// Seven bars that follow your voice.
struct Waveform: View {
    let level: Float
    private let weights: [CGFloat] = [0.35, 0.6, 0.85, 1, 0.85, 0.6, 0.35]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(weights.indices, id: \.self) { i in
                Capsule().fill(Theme.accent)
                    .frame(width: 3, height: 4 + 16 * CGFloat(level) * weights[i])
            }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}
