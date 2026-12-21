import SilentKit
import SwiftUI

/// What you see when you click the menu bar icon.
struct MenuView: View {
    @ObservedObject var engine: DictationEngine
    let open: (AppDelegate.Screen) -> Void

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

            Picker("", selection: Binding(get: { engine.settings.inputMode }, set: { m in engine.update { $0.inputMode = m } })) {
                ForEach(InputMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            Card(padding: 12) {
                HStack(spacing: 12) {
                    ReadinessRing(clips: engine.clipCount, accuracy: nil).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lip learning").font(.system(size: 12, weight: .semibold))
                        Text(learningLine).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }

            Divider()
            VStack(spacing: 2) {
                row("Open SilentType…", "macwindow") { open(.main) }
                row("Settings…", "gearshape") { open(.settings) }
                if engine.last != nil { row("Copy last dictation", "doc.on.doc") { engine.copyLast() } }
                if !Permission.allGranted || !engine.settings.finishedWelcome { row("Finish setup…", "checkmark.shield") { open(.welcome) } }
                row("Quit SilentType", "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var ready: Bool { engine.speechReady && Permission.allGranted }

    private var statusLine: String {
        if !engine.speechReady { return engine.speechStatusText }
        if !Permission.allGranted { return "A permission is missing" }
        return engine.settings.keyMode.shortHint(engine.settings.dictationKeyLabel)
    }

    private var learningLine: String {
        if let acc = engine.learning.latest?.wordAccuracy { return "\(engine.clipCount) dictations · reads you \(LipPercent.text(acc))" }
        return "\(engine.clipCount) of about \(Learning.typicalClipsNeeded) dictations"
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
