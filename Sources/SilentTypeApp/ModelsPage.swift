import SilentKit
import SwiftUI

/// Models: one compact table per job (dictation, lip reading, AI cleanup), each row selectable in place.
struct ModelsPage: View {
    enum Section: String { case voice, lips, cleanup }
    enum Source { case local, keys }

    @ObservedObject var engine: DictationEngine
    @State private var section: Section = Section(rawValue: UserDefaults.standard.string(forKey: "debugModelsTab") ?? "") ?? .voice
    @State private var source: Source = .local
    @State private var ollamaModels: [String] = []
    @State private var keys: Set<String> = []
    @State private var tests: [String: (ok: Bool, text: String)] = [:]
    @State private var testing: Set<String> = []
    @State private var editingKey: String?
    @State private var removing: ModelInfo?
    @State private var copiedCommand = false
    @StateObject private var downloads = VoiceDownloads()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            PageTabs(items: [("Dictation", Section.voice), ("AI cleanup", .cleanup), ("Lip reading (Labs)", .lips)], selection: $section)
                .padding(.top, -Space.s)
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                Text(subtitle).font(Typo.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if section == .cleanup {
                    PageTabs(items: [("On this Mac", Source.local), ("Your API keys", .keys)], selection: $source)
                        .fixedSize()
                }
            }

            switch section {
            case .voice:
                scoreTable(ModelCatalog.voice.filter(\.available), footer: true)
                VoiceScoreCard(engine: engine, installed: downloads.installed).padding(.top, Space.m)
            case .lips: scoreTable(ModelCatalog.lips, footer: false)
            case .cleanup:
                cleanupTable
                cleanupOptions.padding(.top, Space.m)
            }
        }
        .onAppear(perform: refreshKeys)
        .onReceive(NotificationCenter.default.publisher(for: .openModelsSection)) { note in
            if let raw = note.object as? String, let s = Section(rawValue: raw) {
                section = s
                if s == .cleanup { source = .keys }
            }
        }
        .task {
            // Keep checking Ollama while this page is open, so a model you pull shows up by itself.
            while !Task.isCancelled {
                let found = await OllamaCleanup.installedModels(settings: engine.settings)
                if found != ollamaModels { ollamaModels = found }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        .confirmationDialog("Remove \(removing?.name ?? "this model")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let m = removing { downloads.remove(m.id) }; removing = nil }
        } message: {
            Text("This frees \(removing.map { "\($0.downloadMB) MB" } ?? "space"). Other apps that share this copy, such as FluidVoice, will need to download it again.")
        }
    }

    private var subtitle: String {
        switch section {
        case .voice: return "Pick the model that turns your voice into text. Every one runs on this Mac."
        case .lips: return "Nothing to choose here: these work together. The main lip reader does the reading, your adapter tunes it to you, and the second reader is an optional extra."
        case .cleanup: return source == .local
            ? "Optional. Pick the AI that tidies your text. These run on this Mac."
            : "Optional. Your own key; only the text is sent, never audio or video."
        }
    }

    // MARK: Dictation and lip reading

    private func scoreTable(_ models: [ModelInfo], footer: Bool) -> some View {
        ModelTable {
            HStack(spacing: 14) {
                Text("MODEL").padding(.leading, section == .lips ? 52 : 70)
                Spacer()
                Text("ACCURACY").lineLimit(1).fixedSize().frame(width: 72, alignment: .leading)
                Text("SPEED").frame(width: 58, alignment: .leading)
                Text("FEATURES").frame(width: 112, alignment: .leading)
            }
        } rows: {
            ForEach(Array(models.enumerated()), id: \.element.id) { i, m in
                if i > 0 { Divider() }
                scoreRow(m)
            }
        } footer: {
            if footer {
                HStack(spacing: 14) {
                    Text(storageText).foregroundStyle(.secondary)
                    Button("Show in Finder") {
                        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                            .appendingPathComponent("FluidAudio/Models")
                        NSWorkspace.shared.open(dir)
                    }
                    .buttonStyle(.link)
                    Spacer()
                    Text("Ratings are relative, for comparing models.").foregroundStyle(.tertiary)
                }
            } else {
                Text("How well your lip adapter reads you is measured as you dictate, and shown in Lip learning.").foregroundStyle(.secondary)
            }
        }
    }

    private func scoreRow(_ m: ModelInfo) -> some View {
        let selected = inUse(m)
        return HStack(alignment: .center, spacing: 14) {
            // The lip readers add to each other, so they get no choose-one button.
            if m.kind != .lips { Radio(on: selected, enabled: use(m) != nil) { use(m)?() } }
            ModelTile(id: m.id)
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(m.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                        if let badge = m.badges.first(where: { $0 == "Recommended" }) { Badge(text: badge, strong: true) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(m.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                        if let badge = m.badges.first(where: { $0 == "Recommended" }) { Badge(text: badge, strong: true) }
                    }
                }
                Text(m.bestFor).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                voiceActions(m).padding(.top, 2)
            }
            Spacer(minLength: 8)
            Score(value: m.accuracy).frame(width: 72, alignment: .leading)
            Score(value: m.speed).frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Feature(text: m.downloadMB == 0 ? "No download" : sizeText(m.downloadMB))
                Feature(text: m.languages.hasPrefix("English") && !m.languages.contains("+") && !m.languages.contains("more") ? "English" : "Multilingual")
                if m.ramMB > 0 && fits(m) { Feature(text: "Fits your Mac") }
            }
            .frame(width: 112, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(selected && m.kind != .lips ? Theme.violet.opacity(0.09) : Color.clear)
        .opacity(m.available || (m.kind == .lips && engine.learning.adapterInstalled) ? 1 : 0.55)
    }

    private var adapterStatus: String {
        guard let score = engine.learning.silentAccuracy else { return "In use" }
        return "In use \u{00B7} reads \(LipPercent.text(score)) of your words right \(engine.learning.silentScore == nil ? "when you speak" : "in silence")"
    }

    @ViewBuilder private func voiceActions(_ m: ModelInfo) -> some View {
        if !m.available {
            Text(m.kind != .lips ? "Coming soon" : engine.learning.adapterInstalled ? adapterStatus : "Made when you tune it in Lip learning").font(.caption).foregroundStyle(.secondary)
        } else if m.id == "auto-avsr-vsr" {
            if let p = engine.lipDownload {
                HStack(spacing: 8) {
                    ProgressView(value: p).frame(width: 140)
                    Text("\(Int(p * Double(LipModelPackage.main.sizeMB))) of \(LipModelPackage.main.sizeMB) MB").font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            } else if engine.lipModelReady {
                HStack(spacing: 12) {
                    Text("In use").font(.caption).foregroundStyle(Theme.green)
                    LinkButton(title: "Remove", icon: "trash", tint: .red) { engine.removeLipModel() }
                }
            } else {
                HStack(spacing: 12) {
                    LinkButton(title: "Download", icon: "arrow.down.circle", tint: Theme.violet) { engine.downloadLipModel() }
                    if let e = engine.lipDownloadError { Text(e).font(.caption).foregroundStyle(.red).lineLimit(1) }
                }
            }
        } else if m.id == "flare-large" {
            SecondReaderControls(engine: engine)
        } else if m.kind == .lips {
            Text(engine.learning.adapterInstalled ? "Trained" : "Not trained yet").font(.caption).foregroundStyle(.secondary)
        } else if let p = downloads.progress[m.id] {
            HStack(spacing: 8) {
                ProgressView(value: p).frame(width: 140)
                Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        } else if inUse(m) {
            Text(engine.speechReady ? "In use" : engine.speechStatusText).font(.caption).foregroundStyle(Theme.green)
        } else if m.id == "apple-speech" {
            Text("Built into macOS").font(.caption).foregroundStyle(.secondary)
        } else if m.id == NemotronModel.id && !downloads.installed.contains(m.id) {
            Text("Download needs access from FluidInference").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        } else if m.id == NemotronModel.id {
            Text("On this Mac").font(.caption).foregroundStyle(.secondary)
        } else if downloads.installed.contains(m.id) {
            LinkButton(title: "Remove", icon: "trash", tint: .red) { removing = m }
        } else {
            HStack(spacing: 12) {
                LinkButton(title: "Download", icon: "arrow.down.circle", tint: Theme.violet) { downloads.download(m.id) }
                if let e = downloads.failures[m.id] { Text("Failed: \(e)").font(.caption).foregroundStyle(.red).lineLimit(1) }
            }
        }
    }

    // MARK: AI cleanup

    /// How cleanup behaves, whichever AI is picked above.
    private var cleanupOptions: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionTitle(title: "Options", detail: "Apply to whichever AI you pick.")
            Card(rows: true) {
                OptionRow(title: "Time limit", help: "If cleanup takes longer, SilentType types your words without it.") {
                    Picker("", selection: Binding(get: { engine.settings.cleanupDeadline },
                                                  set: { v in engine.update { $0.cleanupDeadline = v } })) {
                        Text("2 seconds").tag(2.0); Text("4 seconds").tag(4.0); Text("8 seconds").tag(8.0)
                    }.labelsHidden().frame(width: 130)
                }
                Divider()
                OptionRow(title: "Skip short dictations", help: "Under four words are typed straight away, with no AI.") {
                    Toggle("", isOn: Binding(get: { engine.settings.skipShortCleanup },
                                             set: { v in engine.update { $0.skipShortCleanup = v } }))
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    private var cleanupTable: some View {
        let rows = ModelCatalog.cleanup.filter { ($0.runsOn == "Cloud") == (source == .keys) }
        return ModelTable {
            HStack(spacing: 14) {
                Text("MODEL").padding(.leading, 70)
                Spacer()
                Text("STATUS").frame(width: 160, alignment: .leading)
                Color.clear.frame(width: 28, height: 1)
            }
        } rows: {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, m in
                if i > 0 { Divider() }
                cleanupRow(m)
            }
        } footer: {
            HStack(spacing: 18) {
                if source == .local {
                    Link(destination: URL(string: "https://ollama.com/search")!) {
                        Label("Find more Ollama models", systemImage: "plus")
                    }
                    Text("Cleanup models download only when you click Download.").foregroundStyle(.secondary)
                } else {
                    Label("Keys live in your Mac's Keychain.", systemImage: "lock.fill").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }

    private func cleanupRow(_ m: ModelInfo) -> some View {
        let selected = inUse(m)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                Radio(on: selected, enabled: use(m) != nil) { use(m)?() }
                ModelTile(id: m.id)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(m.name).font(.system(size: 14, weight: .semibold))
                        if m.id == "s1-mini" { Text("by Superwhisper").font(.callout).foregroundStyle(.secondary) }
                    }
                    Text(detail(m)).font(.system(size: 12)).lineLimit(1).foregroundStyle(.secondary)
                        .lineLimit(2).textSelection(.enabled)
                }
                Spacer(minLength: 8)
                let s = status(m)
                HStack(spacing: 6) {
                    if testing.contains(m.id) { ProgressView().controlSize(.mini) } else { Circle().fill(s.color).frame(width: 7, height: 7) }
                    Text(testing.contains(m.id) ? "Testing…" : s.text).font(.callout).foregroundStyle(.secondary)
                }
                .frame(width: 160, alignment: .leading)
                menu(m).frame(width: 28)
            }
            if m.id == "s1-mini", !engine.s1Downloaded {
                VStack(alignment: .leading, spacing: 8) {
                    if let p = engine.s1Download {
                        HStack(spacing: 10) {
                            ProgressView(value: p).frame(width: 220)
                            Text("\(Int(p * Double(m.downloadMB))) of \(m.downloadMB) MB")
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        }
                    } else {
                        Text("Runs inside SilentType, no Ollama needed. Downloads once, 484 MB.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button { engine.downloadS1() } label: { Label("Download", systemImage: "arrow.down.circle") }
                            .buttonStyle(.borderedProminent)
                    }
                    if let e = engine.s1DownloadError {
                        Text(e).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .controlSize(.regular)
                .padding(.leading, 70)
            }
            if let t = tests[m.id], !t.ok {
                Text(t.text).font(.caption).foregroundStyle(.orange).padding(.leading, 70)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let account = account(m), editingKey == m.id || !keys.contains(account) {
                KeyField(account: account, provider: m.name, settings: engine.settings) { refreshKeys(); editingKey = nil }
                    .padding(.leading, 70)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(selected ? Theme.violet.opacity(0.09) : Color.clear)
    }

    private func detail(_ m: ModelInfo) -> String {
        switch m.id {
        case "apple-intelligence": return "Apple's on-device model."
        case "ollama":
            let others = ollamaModels.filter { !S1Mini.matches($0) }
            if S1Mini.matches(engine.settings.ollamaModel) || !others.contains(engine.settings.ollamaModel) { return others.first ?? "No models installed" }
            return engine.settings.ollamaModel
        case "s1-mini": return engine.s1Downloaded ? "Built in · English" : "Built in · 484 MB · English"
        case "openai": return engine.settings.openAIModel
        case "anthropic": return engine.settings.anthropicModel
        default: return m.bestFor
        }
    }

    private func status(_ m: ModelInfo) -> (text: String, color: Color) {
        if let t = tests[m.id] { return t.ok ? ("Connection tested", Theme.green) : ("Test failed", .orange) }
        switch m.id {
        case "apple-intelligence": return AppleIntelligenceCleanup.isAvailable ? ("Ready", Theme.green) : ("Turned off in macOS", .orange)
        case "ollama": return ollamaModels.contains(where: { !S1Mini.matches($0) }) ? ("Running", Theme.green) : ("Not running", .orange)
        case "s1-mini": return engine.s1Downloaded ? ("Downloaded", Theme.green) : ("Not downloaded", .secondary)
        default:
            guard let account = account(m) else { return ("", .clear) }
            return keys.contains(account) ? ("Key saved", Theme.green) : ("No key", .secondary)
        }
    }

    private func menu(_ m: ModelInfo) -> some View {
        Menu {
            Button("Test connection") { test(m) }.disabled(!canTest(m))
            if m.id == "ollama" {
                Menu("Model") {
                    ForEach(ollamaModels.filter { !S1Mini.matches($0) }, id: \.self) { name in
                        Button(name) { engine.update { $0.cleanup = .ollama; $0.ollamaModel = name } }
                    }
                }
                Button("Refresh models") { Task { ollamaModels = await OllamaCleanup.installedModels(settings: engine.settings) } }
            }
            if m.id == "s1-mini" {
                if engine.s1Downloaded {
                    Button("Remove download", role: .destructive) { engine.removeS1() }
                } else {
                    Button("Download") { engine.downloadS1() }.disabled(engine.s1Download != nil)
                }
            }
            if let account = account(m), keys.contains(account) {
                Button("Change key…") { editingKey = m.id }
                Button("Remove key", role: .destructive) {
                    Keychain.set(nil, for: account); tests[m.id] = nil; refreshKeys()
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 28, height: 22).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func canTest(_ m: ModelInfo) -> Bool {
        switch m.id {
        case "apple-intelligence": return AppleIntelligenceCleanup.isAvailable
        case "ollama": return ollamaModels.contains(where: { !S1Mini.matches($0) })
        case "s1-mini": return engine.s1Downloaded
        default: return account(m).map(keys.contains) ?? false
        }
    }

    private func test(_ m: ModelInfo) {
        var settings = engine.settings
        switch m.id {
        case "ollama": if S1Mini.matches(settings.ollamaModel) { settings.ollamaModel = detail(m) }
        default: break
        }
        let service: CleanupService?
        switch m.id {
        case "apple-intelligence": service = AppleIntelligenceCleanup()
        case "s1-mini": service = BuiltInS1Cleanup()
        case "ollama": service = OllamaCleanup(settings: settings)
        case "openai": service = OpenAICleanup(settings: settings)
        case "anthropic": service = AnthropicCleanup(settings: settings)
        default: service = nil
        }
        guard let service else { return }
        testing.insert(m.id); tests[m.id] = nil
        Task {
            let request = CleanupRequest(source: .speech, candidates: ["um so can you send me the deck by uh friday no thursday"], words: [])
            do {
                let reply = try await service.clean(request)
                tests[m.id] = reply.isEmpty ? (false, "It answered with nothing.") : (true, reply)
            } catch {
                tests[m.id] = (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            testing.remove(m.id)
        }
    }

    // MARK: Selection

    private func account(_ m: ModelInfo) -> String? {
        switch m.id {
        case "openai": return Keychain.openAI
        case "anthropic": return Keychain.anthropic
        default: return nil
        }
    }

    private func refreshKeys() {
        keys = Set([Keychain.openAI, Keychain.anthropic].filter { Keychain.get($0) != nil })
    }

    private func inUse(_ m: ModelInfo) -> Bool {
        let s = engine.settings
        let ollamaOK = ollamaModels.contains(s.ollamaModel)
        switch m.id {
        case s.voiceModel: return true
        case "auto-avsr-vsr": return engine.lipModelReady
        case "my-lip-adapter": return engine.learning.adapterInstalled
        case "flare-large": return engine.readsFace
        case "apple-intelligence":
            switch s.cleanup {
            case .appleIntelligence, .automatic: return true
            case .ollama: return !ollamaOK
            case .s1Mini: return !engine.s1Downloaded
            case .openAI: return !keys.contains(Keychain.openAI)
            case .anthropic: return !keys.contains(Keychain.anthropic)
            default: return false
            }
        case "ollama": return s.cleanup == .ollama && ollamaOK && !S1Mini.matches(s.ollamaModel)
        case "s1-mini": return s.cleanup == .s1Mini && engine.s1Downloaded
        case "openai": return s.cleanup == .openAI && keys.contains(Keychain.openAI)
        case "anthropic": return s.cleanup == .anthropic && keys.contains(Keychain.anthropic)
        default: return false
        }
    }

    private func use(_ m: ModelInfo) -> (() -> Void)? {
        guard !inUse(m), m.available else { return nil }
        switch m.id {
        case "apple-intelligence":
            return AppleIntelligenceCleanup.isAvailable ? { engine.update { $0.cleanup = .appleIntelligence } } : nil
        case "ollama":
            let name = detail(m)
            guard ollamaModels.contains(name) else { return nil }
            return { engine.update { $0.cleanup = .ollama; $0.ollamaModel = name } }
        case "s1-mini":
            return engine.s1Downloaded ? { engine.update { $0.cleanup = .s1Mini } } : nil
        case "openai":
            return keys.contains(Keychain.openAI) ? { engine.update { $0.cleanup = .openAI } } : nil
        case "anthropic":
            return keys.contains(Keychain.anthropic) ? { engine.update { $0.cleanup = .anthropic } } : nil
        default:
            guard m.kind == .voice, downloads.installed.contains(m.id) else { return nil }
            return { engine.update { $0.voiceModel = m.id } }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Fits comfortably when the model needs under a quarter of this Mac's memory.
    private func fits(_ m: ModelInfo) -> Bool {
        Double(m.ramMB) < Double(ProcessInfo.processInfo.physicalMemory) / 1_048_576 / 4
    }

    private var storageText: String {
        let mb = ModelCatalog.voice.filter { downloads.installed.contains($0.id) }.reduce(0) { $0 + $1.downloadMB }
        return "Voice models use \(sizeText(mb)) on this Mac"
    }

    private func sizeText(_ mb: Int) -> String {
        mb >= 1000 ? String(format: "%.1f GB", Double(mb) / 1000) : "\(mb) MB"
    }
}

// MARK: - Pieces

/// Download, switch and remove for the second lip reader. It only reads in Silent mode, so this says
/// when that is off.
private struct SecondReaderControls: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let p = engine.secondReaderDownload {
                HStack(spacing: 8) {
                    ProgressView(value: p).frame(width: 140)
                    Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else if engine.secondReaderInstalled {
                HStack(spacing: 12) {
                    Toggle("Use it", isOn: Binding(get: { engine.settings.secondLipReader }, set: { v in engine.update { $0.secondLipReader = v } }))
                        .toggleStyle(.switch).controlSize(.mini).font(.callout)
                    LinkButton(title: "Remove", icon: "trash", tint: .red) { engine.removeSecondReader() }
                }
            } else if engine.lipModelReady {
                LinkButton(title: "Download", icon: "arrow.down.circle", tint: Theme.violet) { engine.downloadSecondReader() }
            } else {
                note("Download the main lip reader first.")
            }
            if let problem = engine.secondReaderProblem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if !engine.settings.silentLab {
                note("Only works in Silent mode, which is off.")
                LinkButton(title: "Turn on Silent mode", icon: "mouth", tint: Theme.violet) { engine.update { $0.silentLab = true } }
            }
            note("The second reader also saves a small grey picture of your face with each new clip, on this Mac only.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A rounded table: header row, rows, optional footer.
private struct ModelTable<Header: View, Rows: View, Footer: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var rows: Rows
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            header
                .font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            rows
            if Footer.self != EmptyView.self {
                Divider()
                footer.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 11)
            }
        }
        .background(Theme.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardStroke))
    }
}

private extension ModelTable where Footer == EmptyView {
    init(@ViewBuilder header: () -> Header, @ViewBuilder rows: () -> Rows) {
        self.init(header: header, rows: rows) { EmptyView() }
    }
}

private struct Radio: View {
    let on: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.25)), lineWidth: on ? 2 : 1.5)
                if on { Circle().fill(Theme.accent).padding(5) }
            }
            .frame(width: 20, height: 20)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled && !on)
        .help(on ? "In use" : enabled ? "Use this model" : "Not ready yet")
    }
}

/// A small icon tile for each model family. Our own symbols, no third-party logos.
private struct ModelTile: View {
    let id: String

    private var symbol: (String, Color) {
        switch id {
        case let s where s.hasPrefix("parakeet"): return ("waveform", Theme.violet)
        case let s where s.hasPrefix("fluid"): return ("drop.fill", .cyan)
        case let s where s.hasPrefix("cohere"): return ("circle.hexagongrid.fill", .orange)
        case "apple-speech", "apple-intelligence": return ("apple.logo", .primary)
        case "auto-avsr-vsr": return ("mouth.fill", Theme.pink)
        case "flare-large": return ("face.dashed", Theme.violet)
        case "my-lip-adapter": return ("person.crop.circle.badge.checkmark", Theme.green)
        case "ollama": return ("shippingbox.fill", .primary)
        case "s1-mini": return ("sparkles", Theme.violet)
        case "openai": return ("cloud.fill", .teal)
        case "anthropic": return ("asterisk", .orange)
        default: return ("cpu", .secondary)
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.primary.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .overlay(Image(systemName: symbol.0).font(.system(size: 17, weight: .semibold)).foregroundStyle(symbol.1))
            .frame(width: 38, height: 38)
    }
}

private struct Score: View {
    let value: Int
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "cellularbars", variableValue: Double(value) / 5)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(value == 0 ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Theme.accent))
            Text(value == 0 ? "—" : String(format: "%.1f", Double(value)))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
        }
        .help(value == 0 ? "Measured after training" : "\(value) of 5")
    }
}

private struct Feature: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.green).frame(width: 6, height: 6)
            Text(text).font(.system(size: 12))
        }
    }
}

private struct Badge: View {
    let text: String
    var strong = false
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(strong ? Color.white : Color.primary)
            .background(Capsule().fill(strong ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.violet.opacity(0.15))))
            .fixedSize()
    }
}

private struct LinkButton: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(title, systemImage: icon).font(.callout) }
            .buttonStyle(.plain)
            .foregroundStyle(tint)
    }
}
