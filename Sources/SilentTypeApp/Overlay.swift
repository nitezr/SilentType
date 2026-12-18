import AppKit
import Combine
import SwiftUI

/// A small floating capsule at the bottom of the screen that shows what SilentType is doing.
/// It never takes focus, so the text still goes to the app you were typing in.
@MainActor
final class Overlay {
    private let panel: NSPanel
    private var watcher: AnyCancellable?

    init(engine: DictationEngine) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 96),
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
            if phase == .idle || !engine.settings.showPreview && phase != .watching {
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
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 36))
    }
}

struct OverlayView: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 440)
        .fixedSize(horizontal: true, vertical: true)
        .background(Capsule().fill(Theme.night.opacity(0.92)))
        .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: 1.2).opacity(engine.phase == .watching ? 1 : 0.35))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.18), value: engine.phase)
    }

    @ViewBuilder private var leading: some View {
        switch engine.phase {
        case .watching:
            ZStack {
                if let mouth = engine.mouth {
                    Image(decorative: mouth, scale: 1).resizable().interpolation(.medium)
                } else {
                    Color.black
                    Image(systemName: "face.dashed").foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(engine.faceVisible ? Theme.green : Theme.amber, lineWidth: 2))
        case .reading, .polishing:
            ProgressView().controlSize(.small).tint(.white).frame(width: 44, height: 44)
        case .typed:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(Theme.green)
                .frame(width: 44, height: 44)
        case .problem:
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 26)).foregroundStyle(Theme.amber)
                .frame(width: 44, height: 44)
        case .idle:
            EmptyView()
        }
    }

    private var title: String {
        switch engine.phase {
        case .watching: return engine.faceVisible ? "Watching your lips…" : "Looking for your face…"
        case .reading: return "Reading your lips…"
        case .polishing: return "Polishing the sentence…"
        case .typed: return "Typed"
        case .problem: return "Didn't catch that"
        case .idle: return ""
        }
    }

    private var detail: String? {
        switch engine.phase {
        case .watching: return "Release \(engine.settings.dictationKey.short) when you're done · Esc cancels"
        case .typed(let text): return text
        case .problem(let why): return why
        default: return nil
        }
    }
}
