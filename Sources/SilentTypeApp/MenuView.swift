import SilentKit
import SwiftUI

/// What you see when you click the menu bar icon.
struct MenuView: View {
    @ObservedObject var engine: DictationEngine
    let open: (AppDelegate.Screen) -> Void
    @State private var recent: [SilentKit.Dictation] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BrandMark(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SilentType").font(.system(size: 14, weight: .bold))
                    Text(statusLine).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                StatusChip(text: ready ? "Ready" : "Setup", color: ready ? Theme.green : Theme.amber)
            }

            Card(padding: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "keyboard").foregroundStyle(Theme.accent)
                    Text("Hold **\(engine.settings.dictationKey.label)** and mouth your words.")
                        .font(.system(size: 12))
                }
            }

            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("RECENT").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    ForEach(recent.prefix(3), id: \.date) { item in
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.text, forType: .string)
                        } label: {
                            Text(item.text).font(.system(size: 12)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .help("Click to copy")
                    }
                }
            }

            Divider()
            VStack(spacing: 2) {
                row("Vocabulary…", "character.book.closed") { open(.vocabulary) }
                row("Settings…", "gearshape") { open(.settings) }
                if !Permission.allGranted { row("Finish setup…", "checkmark.shield") { open(.welcome) } }
                row("Quit SilentType", "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { recent = History.recent(limit: 3) }
    }

    private var ready: Bool { engine.modelReady && Permission.allGranted }

    private var statusLine: String {
        if !engine.modelReady { return engine.modelStatus }
        if !Permission.allGranted { return "A permission is missing" }
        return "Cleanup: \(engine.settings.cleanup.label)"
    }

    private func row(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
            }
            .font(.system(size: 13))
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
