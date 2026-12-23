import SilentKit
import SwiftUI

/// What you see when you click the menu bar icon.
struct MenuView: View {
    @ObservedObject var engine: DictationEngine
    let open: (AppDelegate.Screen) -> Void
    var pasteLast: () -> Void = {}
    @State private var recent: [SilentKit.Dictation] = []
    @State private var mics: [AudioDevices.Input] = []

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
                    ReadinessRing(accuracy: engine.learning.silentAccuracy, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lip learning").font(.system(size: 12, weight: .semibold))
                        Text(learningLine).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }

            Divider()
            VStack(spacing: 2) {
                if engine.last != nil {
                    row("Paste last dictation", "arrow.uturn.down", shortcut: engine.settings.pasteLastShortcut?.label) { pasteLast() }
                    row("Copy last dictation", "doc.on.doc") { engine.copyLast() }
                }
                if !recent.isEmpty {
                    submenu("Recent", "clock") {
                        ForEach(recent.reversed(), id: \.date) { d in
                            Button(Self.short(d.text)) { engine.copy(d.text) }
                        }
                        Divider()
                        Text("Click one to copy it")
                    }
                }
                submenu("Cleanup", "wand.and.stars", value: cleanupChoice.label) {
                    Picker("", selection: Binding(get: { cleanupChoice }, set: { setCleanup($0) })) {
                        ForEach(CleanupChoice.allCases, id: \.self) { c in
                            Text(c.label).tag(c).disabled(c == .cloud && cloudEngine == nil)
                        }
                    }
                    .pickerStyle(.inline).labelsHidden()
                    if cloudEngine == nil { Text("Add an API key in Models to use the cloud") }
                }
                if mics.count > 1 {
                    submenu("Microphone", "mic", value: mics.first.map { engine.settings.micNames[$0.uid] ?? $0.name }) {
                        Picker("", selection: Binding(get: { mics.first?.uid ?? "" }, set: { uid in engine.useMicrophone(uid); refresh() })) {
                            ForEach(mics) { Text($0.name).tag($0.uid) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                }
                Divider().padding(.vertical, 4)
                row("Open SilentType…", "macwindow") { open(.main) }
                row("Settings…", "gearshape") { open(.settings) }
                if !Permission.allGranted || !engine.settings.finishedWelcome { row("Finish setup…", "checkmark.shield") { open(.welcome) } }
                row("Quit SilentType", "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear(perform: refresh)
        .onChange(of: engine.last?.date) { _, _ in refresh() }
    }

    private func refresh() {
        recent = engine.settings.saveHistory ? History.recent(limit: 5) : []
        let connected = AudioDevices.inputs()
        mics = AudioDevices.order(priority: engine.settings.micPriority).compactMap { uid in connected.first { $0.uid == uid } }
    }

    private static func short(_ text: String) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        return one.count > 48 ? String(one.prefix(47)) + "\u{2026}" : one
    }

    // MARK: Cleanup switch

    enum CleanupChoice: CaseIterable { case local, cloud, off
        var label: String {
            switch self {
            case .local: return "On this Mac"
            case .cloud: return "Cloud (your key)"
            case .off: return "Off"
            }
        }
    }

    private var cleanupChoice: CleanupChoice {
        switch engine.settings.cleanup {
        case .off: return .off
        case .openAI, .anthropic: return .cloud
        default: return .local
        }
    }

    /// The cloud service to switch to: the one already chosen, else whichever has a key.
    private var cloudEngine: CleanupEngine? {
        let cur = engine.settings.cleanup
        if (cur == .openAI && Keychain.get(Keychain.openAI) != nil) || (cur == .anthropic && Keychain.get(Keychain.anthropic) != nil) { return cur }
        if Keychain.get(Keychain.anthropic) != nil { return .anthropic }
        if Keychain.get(Keychain.openAI) != nil { return .openAI }
        return nil
    }

    private func setCleanup(_ c: CleanupChoice) {
        switch c {
        case .off: engine.update { $0.cleanup = .off }
        case .local:
            if cleanupChoice != .local { engine.update { $0.cleanup = .automatic } }
        case .cloud:
            if let e = cloudEngine { engine.update { $0.cleanup = e } }
        }
    }

    private var ready: Bool { engine.speechReady && Permission.allGranted }

    private var statusLine: String {
        if !engine.speechReady { return engine.speechStatusText }
        if !Permission.allGranted { return "A permission is missing" }
        return engine.settings.keyMode.shortHint(engine.settings.dictationKeyLabel)
    }

    private var learningLine: String {
        if let acc = engine.learning.silentAccuracy { return "\(engine.clipCount) dictations · reads you \(LipPercent.text(acc))" }
        return "\(engine.clipCount) dictations · not checked yet"
    }

    /// A row that opens a list of choices, like a submenu.
    private func submenu<Content: View>(_ title: String, _ symbol: String, value: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        Menu { content() } label: {
            HStack {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
                if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 13))
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private func row(_ title: String, _ symbol: String, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
                if let shortcut { Text(shortcut).foregroundStyle(.secondary) }
            }
            .font(.system(size: 13))
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
