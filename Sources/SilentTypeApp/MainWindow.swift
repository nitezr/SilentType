import AppKit
import SilentKit
import SwiftUI

/// The main window: a sidebar with everything SilentType does.
struct MainWindow: View {
    enum Page: String, CaseIterable, Identifiable {
        case home, models, learning, airpods, vocabulary, writing, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "Home"
            case .models: return "Models"
            case .learning: return "Lip learning"
            case .airpods: return "AirPods motion"
            case .vocabulary: return "Vocabulary"
            case .writing: return "Writing style"
            case .settings: return "Settings"
            }
        }

        var symbol: String {
            switch self {
            case .home: return "house"
            case .models: return "cpu"
            case .learning: return "mouth"
            case .airpods: return "airpodspro"
            case .vocabulary: return "character.book.closed"
            case .writing: return "text.alignleft"
            case .settings: return "gearshape"
            }
        }
    }

    @ObservedObject var engine: DictationEngine
    @State var page: Page = Page(rawValue: UserDefaults.standard.string(forKey: "debugPage") ?? "") ?? .home

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { p in
                Label(p.title, systemImage: p.symbol).tag(p)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                PrivacyBadge().padding(.horizontal, 10).padding(.bottom, 12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 260)
        } detail: {
            ScrollView {
                Group {
                    switch page {
                    case .home: HomePage(engine: engine, go: { page = $0 })
                    case .models: ModelsPage(engine: engine)
                    case .learning: LearningPage(engine: engine)
                    case .airpods: AirPodsPage(engine: engine)
                    case .vocabulary: VocabularyView(embedded: true)
                    case .writing: WritingPage(engine: engine)
                    case .settings: SettingsPage(engine: engine)
                    }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(page.title)
        }
        .frame(minWidth: 820, minHeight: 600)
    }
}

/// Always visible: the promise that nothing leaves the Mac.
struct PrivacyBadge: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 11))
                .foregroundStyle(Theme.green)
            Text("Your voice, video and lip data stay on this Mac.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Home

struct HomePage: View {
    @ObservedObject var engine: DictationEngine
    let go: (MainWindow.Page) -> Void
    @State private var fix = ""
    @State private var search = ""
    @State private var showFile = false
    @State private var historyVersion = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center, spacing: 20) {
                ReadinessRing(clips: engine.clipCount, accuracy: engine.learning.latest?.wordAccuracy)
                    .frame(width: 120, height: 120)
                VStack(alignment: .leading, spacing: 8) {
                    Text(headline).font(.system(size: 22, weight: .bold))
                    Text(subline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("See lip learning") { go(.learning) }.buttonStyle(QuietButtonStyle())
                }
            }

            StatsStrip(stats: engine.stats, transcribe: { showFile = true })

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "How you dictate", detail: engine.settings.inputMode.explanation)
                Picker("", selection: Binding(get: { engine.settings.inputMode },
                                              set: { m in engine.update { $0.inputMode = m } })) {
                    ForEach(InputMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }

            Card {
                HStack(spacing: 12) {
                    Image(systemName: "keyboard").font(.title2).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Hold **\(engine.settings.dictationKey.label)** while you talk, or tap it to start and tap again to stop.")
                        Text("⌥⇧V pastes the last dictation again · Esc cancels").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusChip(text: engine.speechReady ? "Ready" : "Getting ready", color: engine.speechReady ? Theme.green : Theme.amber)
                }
            }

            if let last = engine.last {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(title: "Last dictation", detail: "Wrong? Type what you meant. SilentType learns from it.")
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(last.text).textSelection(.enabled)
                            HStack {
                                TextField("Correct it…", text: $fix).textFieldStyle(.roundedBorder).onSubmit(saveFix)
                                Button("Save fix", action: saveFix).buttonStyle(QuietButtonStyle()).disabled(fix.isEmpty)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "History", detail: engine.settings.historyDays == 0 ? "Kept on this Mac. Click to copy, right-click for more." : "Kept on this Mac for \(engine.settings.historyDays) days. Click to copy, right-click for more.")
                HStack(spacing: 10) {
                    SearchField(text: $search).frame(maxWidth: 260)
                    Spacer()
                    Button("Export…", action: exportHistory).buttonStyle(.bordered)
                }
                let _ = historyVersion
                let items = History.recent(limit: 200).reversed().filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }
                if items.isEmpty {
                    Text("Nothing yet. Your dictations will show up here.").foregroundStyle(.secondary)
                }
                ForEach(Array(items.prefix(30).enumerated()), id: \.offset) { _, d in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(d.text, forType: .string)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(d.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            Text(d.app ?? "").font(.caption).foregroundStyle(.secondary)
                            Text(d.date, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Copy") { copy(d.text) }
                        Button("Copy original") { copy(d.raw.first ?? d.text) }
                        Divider()
                        Button("Delete", role: .destructive) { History.delete(date: d.date); historyVersion += 1 }
                    }
                    Divider()
                }
            }
        }
        .sheet(isPresented: $showFile) { FileTranscribeSheet(engine: engine) }
        .onAppear { engine.refreshStats() }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func exportHistory() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SilentType history.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? History.exportText().write(to: url, atomically: true, encoding: .utf8)
    }

    private var headline: String {
        let n = engine.clipCount
        if let acc = engine.learning.latest?.wordAccuracy, acc > 0 {
            return "Reads your lips \(Int(acc * 100))%"
        }
        return n == 0 ? "Start dictating" : "Learning your lips"
    }

    private var subline: String {
        let n = engine.clipCount
        if n == 0 { return "Speak as usual. Every dictation also teaches SilentType how your lips move. Most people need \(Learning.typicalClipsNeeded)–200 dictations before going silent." }
        return "\(n) dictations learned so far. Keep dictating by voice; you decide when to switch to silent."
    }

    private func saveFix() {
        engine.correctLast(to: fix)
        fix = ""
    }
}

/// A ring that fills as clips are collected, with the latest lip accuracy inside.
struct ReadinessRing: View {
    let clips: Int
    let accuracy: Double?

    var body: some View {
        let progress = min(1, Double(clips) / Double(Learning.typicalClipsNeeded))
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
            Circle().trim(from: 0, to: progress)
                .stroke(Theme.accentDiagonal, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if let accuracy, accuracy > 0 {
                    Text("\(Int(accuracy * 100))%").font(.system(size: 26, weight: .bold, design: .rounded))
                    Text("lips").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("\(clips)").font(.system(size: 26, weight: .bold, design: .rounded))
                    Text("of \(Learning.typicalClipsNeeded)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Models

struct ModelsPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var tab: ModelInfo.Kind = ModelInfo.Kind(rawValue: UserDefaults.standard.string(forKey: "debugModelsTab") ?? "") ?? .voice
    @State private var ollamaReady = false
    @State private var ollamaModels: [String] = []
    @State private var keys: Set<String> = []
    @StateObject private var downloads = VoiceDownloads()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tab == .cleanup ? "Apple Intelligence and Ollama run on this Mac. OpenAI and Anthropic are optional, use your own key, and send only text. SilentType never downloads cleanup models." : "Every model runs on this Mac. Downloads happen once; after that SilentType works offline.")
                .foregroundStyle(.secondary)
            Picker("", selection: $tab) {
                Text("Voice").tag(ModelInfo.Kind.voice)
                Text("Lips").tag(ModelInfo.Kind.lips)
                Text("Cleanup").tag(ModelInfo.Kind.cleanup)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320)

            if tab == .cleanup {
                sectionHeader("Offline", detail: "Runs on this Mac. Nothing leaves it.")
                cards(models.filter { $0.runsOn != "Cloud" })
                sectionHeader("Online", detail: "Uses your own key and sends only the text.")
                    .padding(.top, 8)
                cards(models.filter { $0.runsOn == "Cloud" })
            } else {
                cards(models)
            }
        }
        .onAppear(perform: refreshKeys)
        .task {
            ollamaModels = await OllamaCleanup.installedModels(settings: engine.settings)
            ollamaReady = !ollamaModels.isEmpty
        }
    }

    private func sectionHeader(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func cards(_ list: [ModelInfo]) -> some View {
        ForEach(list) { m in
            ModelCard(model: m, status: status(m), inUse: inUse(m), needsKey: needsKey(m),
                      download: download(m), progress: downloads.progress[m.id], use: use(m)) {
                if let account = account(m) {
                    Divider().padding(.vertical, 2)
                    KeyField(account: account, provider: m.name, settings: engine.settings) { refreshKeys() }
                }
            }
        }
    }

    private func download(_ m: ModelInfo) -> (() -> Void)? {
        guard m.kind == .voice, m.available, m.id != engine.settings.voiceModel, !downloads.installed.contains(m.id) else { return nil }
        return { downloads.download(m.id) }
    }

    private var models: [ModelInfo] {
        switch tab {
        case .voice: return ModelCatalog.voice
        case .lips: return ModelCatalog.lips
        case .cleanup: return ModelCatalog.cleanup
        }
    }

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

    /// Picked, but can't run yet: Apple Intelligence covers until a key is saved.
    private func needsKey(_ m: ModelInfo) -> Bool {
        guard let account = account(m) else { return false }
        let picked = (m.id == "openai" && engine.settings.cleanup == .openAI) || (m.id == "anthropic" && engine.settings.cleanup == .anthropic)
        return picked && !keys.contains(account)
    }

    private func inUse(_ m: ModelInfo) -> Bool {
        switch m.id {
        case engine.settings.voiceModel: return true
        case "auto-avsr-vsr": return engine.lipModelReady
        case "my-lip-adapter": return engine.learning.adapterInstalled
        case "apple-intelligence":
            if [.appleIntelligence, .automatic].contains(engine.settings.cleanup) { return true }
            if engine.settings.cleanup == .ollama { return !ollamaReady }
            if engine.settings.cleanup == .openAI { return !keys.contains(Keychain.openAI) }
            if engine.settings.cleanup == .anthropic { return !keys.contains(Keychain.anthropic) }
            return false
        case "ollama": return engine.settings.cleanup == .ollama && ollamaReady && !S1Mini.matches(engine.settings.ollamaModel)
        case "s1-mini": return engine.settings.cleanup == .ollama && S1Mini.matches(engine.settings.ollamaModel) && S1Mini.installed(in: ollamaModels) != nil
        case "openai": return engine.settings.cleanup == .openAI && keys.contains(Keychain.openAI)
        case "anthropic": return engine.settings.cleanup == .anthropic && keys.contains(Keychain.anthropic)
        default: return false
        }
    }

    private func status(_ m: ModelInfo) -> String {
        switch m.id {
        case engine.settings.voiceModel: return engine.speechReady ? "On this Mac" : engine.speechStatusText
        case "auto-avsr-vsr": return engine.lipModelReady ? "Installed" : "Not installed"
        case "my-lip-adapter": return engine.learning.adapterInstalled ? "Trained" : "Trains after about 100 dictations"
        case "apple-intelligence": return AppleIntelligenceCleanup.isAvailable ? "Available" : "Turn on Apple Intelligence in System Settings"
        case "ollama": return ollamaReady ? "Installed: \(ollamaModels.joined(separator: ", ")) · using \(engine.settings.ollamaModel)" : "Ollama isn't running, or has no models. Install models in Ollama yourself."
        case "s1-mini": return S1Mini.installed(in: ollamaModels) != nil ? "Installed in Ollama. Ready to use." : "To install, run in Terminal: \(S1Mini.pullCommand)"
        case "openai": return keys.contains(Keychain.openAI) ? "Model \(engine.settings.openAIModel)" : "Paste your key below. Until then, Apple Intelligence does the cleanup."
        case "anthropic": return keys.contains(Keychain.anthropic) ? "Model \(engine.settings.anthropicModel)" : "Paste your key below. Until then, Apple Intelligence does the cleanup."
        default:
            guard m.kind == .voice else { return "" }
            guard m.available else { return "Coming soon to SilentType" }
            if let p = downloads.progress[m.id] { return "Downloading\u{2026} \(Int(p * 100))%" }
            if let e = downloads.failures[m.id] { return "Download failed: \(e)" }
            return downloads.installed.contains(m.id) ? "On this Mac. Ready to use." : "Not downloaded yet"
        }
    }

    private func use(_ m: ModelInfo) -> (() -> Void)? {
        switch m.kind {
        case .voice:
            guard m.available, m.id != engine.settings.voiceModel, downloads.installed.contains(m.id) else { return nil }
            return { engine.update { $0.voiceModel = m.id } }
        case .cleanup:
            if m.id == "s1-mini" {
                guard let tag = S1Mini.installed(in: ollamaModels), !inUse(m) else { return nil }
                return { engine.update { $0.cleanup = .ollama; $0.ollamaModel = tag } }
            }
            let target: CleanupEngine = ["apple-intelligence": .appleIntelligence, "ollama": .ollama, "openai": .openAI, "anthropic": .anthropic][m.id] ?? .appleIntelligence
            return engine.settings.cleanup == target ? nil : { engine.update { $0.cleanup = target } }
        case .lips: return nil
        }
    }
}

struct ModelCard<Extra: View>: View {
    let model: ModelInfo
    let status: String
    let inUse: Bool
    var needsKey = false
    var download: (() -> Void)? = nil
    var progress: Double? = nil
    let use: (() -> Void)?
    @ViewBuilder var extra: Extra

    var body: some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(model.name).font(.system(size: 15, weight: .semibold))
                            ForEach(model.badges, id: \.self) { b in
                                Text(b).font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Theme.violet.opacity(0.15), in: Capsule())
                            }
                        }
                        Text(model.bestFor)
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Group {
                        if inUse {
                            StatusChip(text: "In use", color: Theme.green)
                        } else if needsKey {
                            StatusChip(text: "Needs key", color: .orange)
                        } else if let progress {
                            HStack(spacing: 8) {
                                ProgressView(value: progress).frame(width: 110)
                                Text("\(Int(progress * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 34, alignment: .trailing)
                            }
                            .padding(.top, 8)
                        } else if let download {
                            HStack(spacing: 8) {
                                Button("Download", action: download).controlSize(.large)
                                Button("Use") {}.buttonStyle(PrimaryButtonStyle()).disabled(true).opacity(0.4)
                                    .help("Download the model first")
                            }
                        } else if let use {
                            Button("Use", action: use).buttonStyle(PrimaryButtonStyle())
                        }
                    }
                    .fixedSize()
                }
                Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 14) {
                    GridRow {
                        Dots(label: "Speed", value: model.speed).frame(width: 110, alignment: .leading)
                        Dots(label: "Accuracy", value: model.accuracy).frame(width: 110, alignment: .leading)
                        Fact(label: "Download", value: model.downloadMB == 0 ? "None" : "\(model.downloadMB) MB").frame(width: 100, alignment: .leading)
                        Fact(label: "Languages", value: model.languages)
                    }
                }
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                extra
            }
        }
    }
}

extension ModelCard where Extra == EmptyView {
    init(model: ModelInfo, status: String, inUse: Bool, needsKey: Bool = false, use: (() -> Void)?) {
        self.init(model: model, status: status, inUse: inUse, needsKey: needsKey, use: use) { EmptyView() }
    }
}

struct Dots: View {
    let label: String
    let value: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { i in
                    Circle().fill(i <= value ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.12)))
                        .frame(width: 7, height: 7)
                }
            }
            .help(value == 0 ? "Measured after training" : "\(value) of 5")
        }
    }
}

struct Fact: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12))
        }
    }
}

// MARK: - Lip learning

struct LearningPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 20) {
                ReadinessRing(clips: engine.clipCount, accuracy: engine.learning.latest?.wordAccuracy).frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(engine.clipCount) dictations learned").font(.title2.bold())
                    Text("Each time you dictate by voice, SilentType keeps a small grey picture of your mouth with what you said. That teaches it how your lips move. Audio is never kept.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("How well it reads your lips").font(.headline)
                    if let latest = engine.learning.latest {
                        Text("Right now SilentType gets **\(Int(latest.wordAccuracy * 100))%** of your words right from your lips alone (no sound, before cleanup), measured on your last \(min(20, engine.clipCount)) dictations.")
                            .fixedSize(horizontal: false, vertical: true)
                        AccuracyChart(points: engine.learning.history)
                            .frame(height: 90)
                    } else {
                        Text("Not measured yet. It checks itself every 25 dictations, or you can check now.").foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(engine.checkingLips ? "Checking…" : "Check now") { engine.checkLipReadiness() }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(engine.checkingLips || engine.clipCount == 0 || !engine.lipModelReady)
                        Spacer()
                    }
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Going silent").font(.headline)
                    Text(silentAdvice).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Switch to Silent") { engine.update { $0.inputMode = .silent } }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(engine.settings.inputMode == .silent || !engine.lipModelReady)
                        Button("Try Whisper mode") { engine.update { $0.inputMode = .hybrid } }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(engine.settings.inputMode == .hybrid || !engine.lipModelReady)
                        if engine.settings.inputMode != .voice {
                            Button("Back to Voice") { engine.update { $0.inputMode = .voice } }.buttonStyle(QuietButtonStyle())
                        }
                    }
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    OptionRow(title: "Learn my lips", help: "Turns on the camera while you dictate by voice. Turn off to stop learning.") {
                        Toggle("", isOn: Binding(get: { engine.settings.learnLips }, set: { v in engine.update { $0.learnLips = v } }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Stored on this Mac", help: "\(ByteCountFormatter.string(fromByteCount: Int64(ClipStore.bytes), countStyle: .file)) in ~/Library/Application Support/SilentType/LipClips") {
                        Button("Delete all lip data", role: .destructive) { confirmDelete = true }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
        .onAppear { engine.refreshLearning() }
        .confirmationDialog("Delete all lip clips?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { engine.deleteLipData() }
        } message: {
            Text("SilentType will start learning your lips from zero. This can't be undone.")
        }
    }

    private var silentAdvice: String {
        guard let acc = engine.learning.latest?.wordAccuracy else {
            return "Silent mode works best after \(Learning.typicalClipsNeeded)–200 dictations. You can try it any time; you decide when it's good enough."
        }
        let pct = Int(acc * 100)
        switch acc {
        case ..<0.4: return "At \(pct)% it will still miss a lot. Keep dictating by voice for now, or try Whisper mode, which uses your voice and lips together."
        case ..<0.7: return "At \(pct)% short phrases work well, and cleanup fixes many mistakes. Worth a try."
        default: return "At \(pct)% SilentType reads you well. You're ready to go silent whenever you like."
        }
    }
}

struct AccuracyChart: View {
    let points: [LipReadiness]
    var body: some View {
        GeometryReader { geo in
            let shown = Array(points.suffix(20))
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.accentDiagonal)
                            .frame(height: max(3, (geo.size.height - 14) * p.wordAccuracy))
                        Text("\(p.clips)").font(.system(size: 8)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 28)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

// MARK: - Writing style

struct WritingPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var running: [NSRunningApplication] = []
    @State private var editing: PromptPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Screen context", detail: "Reads the app, the window title and the text around your cursor when you start dictating, so names are spelled right and replies fit. Read on this Mac only, never stored.")
                Card {
                    OptionRow(title: "Use screen context", help: "Password fields and private apps are always skipped.") {
                        Toggle("", isOn: Binding(get: { engine.settings.screenContext }, set: { v in engine.update { $0.screenContext = v } }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Spoken commands", detail: "Say these while you dictate. They work in every mode.")
                Card {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(SpokenFormatting.commands.enumerated()), id: \.offset) { i, c in
                            if i > 0 { Divider().padding(.vertical, 8) }
                            HStack {
                                Text("“\(c.say)”").font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text(c.does).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Clean-up", detail: "What the AI does with your words before they're typed.")
                Card {
                    OptionRow(title: "Remove filler words", help: "Drops um, uh, erm and hmm, and lets the AI drop false starts. Turn off to keep every word.") {
                        Toggle("", isOn: Binding(get: { engine.settings.removeFillers }, set: { v in engine.update { $0.removeFillers = v } }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Default AI prompt", help: "Used in every app that doesn't have its own prompt below.") {
                        Picker("", selection: Binding(get: { engine.settings.defaultPrompt ?? "" },
                                                      set: { v in engine.update { $0.defaultPrompt = v.isEmpty ? nil : v } })) {
                            Text("None").tag("")
                            ForEach(engine.settings.prompts) { Text($0.name).tag($0.id) }
                        }.labelsHidden().frame(width: 200)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    SectionTitle(title: "AI prompts", detail: "Saved instructions for the AI, like \u{201C}Make it concise\u{201D}. Pick one as the default or per app.")
                    Spacer()
                    Button("New prompt\u{2026}") { editing = PromptPreset(name: "", instruction: "") }.fixedSize()
                }
                Card {
                    VStack(spacing: 0) {
                        ForEach(Array(engine.settings.prompts.enumerated()), id: \.element.id) { i, preset in
                            if i > 0 { Divider().padding(.vertical, 8) }
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name).font(.system(size: 13, weight: .medium))
                                    Text(preset.instruction).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    if let e = preset.engine {
                                        Text(e.label.components(separatedBy: " (").first! + ((preset.model ?? "").isEmpty ? "" : " \u{00B7} \(preset.model!)"))
                                            .font(.caption2.weight(.medium)).foregroundStyle(.tint)
                                    }
                                }
                                Spacer(minLength: 12)
                                Button("Edit") { editing = preset }.controlSize(.small)
                                Button(role: .destructive) { delete(preset) } label: { Image(systemName: "trash") }
                                    .controlSize(.small).help("Delete this prompt")
                            }
                        }
                        if engine.settings.prompts.isEmpty {
                            Text("No prompts yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Text("Prompts need AI cleanup (Apple Intelligence, Ollama, OpenAI or Anthropic). They're skipped in apps set to \u{201C}Exactly as said\u{201D}.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Per-app modes", detail: "A writing style and an AI prompt for each app. Chat can be casual, email polished, code exact.")
                Card {
                    VStack(spacing: 0) {
                        ForEach(apps, id: \.id) { app in
                            HStack {
                                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                                Text(app.name).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 8)
                                Picker("", selection: styleBinding(app.id)) {
                                    ForEach(AppStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                                }
                                .labelsHidden().frame(width: 140)
                                .help("Writing style")
                                Picker("", selection: promptBinding(app.id)) {
                                    Text("Default prompt").tag("")
                                    Text("No prompt").tag("none")
                                    ForEach(engine.settings.prompts) { Text($0.name).tag($0.id) }
                                }
                                .labelsHidden().frame(width: 150)
                                .help("AI prompt for this app")
                                Toggle("Private", isOn: privateBinding(app.id)).toggleStyle(.checkbox)
                                    .help("Never read screen context in this app")
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                Text("Apps you have open, plus any you've set up. Everything else uses Standard and the default prompt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }
        .sheet(item: $editing) { preset in
            PromptEditor(preset: preset, settings: engine.settings) { saved in
                engine.update { s in
                    if let i = s.prompts.firstIndex(where: { $0.id == saved.id }) { s.prompts[i] = saved } else { s.prompts.append(saved) }
                }
            }
        }
    }

    private func delete(_ preset: PromptPreset) {
        engine.update { s in
            s.prompts.removeAll { $0.id == preset.id }
            if s.defaultPrompt == preset.id { s.defaultPrompt = nil }
            s.appPrompts = s.appPrompts.filter { $0.value != preset.id }
        }
    }

    private func promptBinding(_ id: String) -> Binding<String> {
        Binding(get: { engine.settings.appPrompts[id] ?? "" },
                set: { v in engine.update { $0.appPrompts[id] = v.isEmpty ? nil : v } })
    }

    private struct AppRow { let id: String; let name: String; let icon: NSImage? }

    private var apps: [AppRow] {
        var rows: [String: AppRow] = [:]
        for app in running { if let id = app.bundleIdentifier { rows[id] = AppRow(id: id, name: app.localizedName ?? id, icon: app.icon) } }
        for id in Set(engine.settings.appStyles.keys).union(engine.settings.appPrompts.keys) where rows[id] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            rows[id] = AppRow(id: id, name: url?.deletingPathExtension().lastPathComponent ?? id,
                              icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) })
        }
        return rows.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func styleBinding(_ id: String) -> Binding<AppStyle> {
        Binding(get: { OutputRules.style(for: id, settings: engine.settings) },
                set: { v in engine.update { $0.appStyles[id] = v } })
    }

    private func privateBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { engine.settings.privateApps.contains(id) },
                set: { v in engine.update { s in
                    if v { if !s.privateApps.contains(id) { s.privateApps.append(id) } } else { s.privateApps.removeAll { $0 == id } }
                } })
    }
}

// MARK: - Settings

struct SettingsPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var cameras: [Camera.Device] = []
    @State private var mics: [AudioDevices.Input] = []
    @State private var copied: String?
    @State private var ollamaModels: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Shortcut", detail: "The key you use to dictate.")
                Card {
                    OptionRow(title: "Dictation key", help: "Pick a key you don't use for anything else.") {
                        Picker("", selection: binding(\.dictationKey)) {
                            ForEach(DictationKey.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 190)
                    }
                    Divider()
                    OptionRow(title: "Hold or tap", help: "Both always work. Hold the key while you talk and let go to finish, or tap once to start hands-free and tap again to stop.") {
                        Image(systemName: "hand.tap").foregroundStyle(.secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Microphone and sounds", detail: "Where SilentType listens, and how it lets you know.")
                Card {
                    OptionRow(title: "Microphone", help: "System default follows whatever macOS uses, such as AirPods when they connect.") {
                        Picker("", selection: Binding(get: { engine.settings.micUID ?? "" },
                                                      set: { v in engine.update { $0.micUID = v.isEmpty ? nil : v } })) {
                            Text("System default").tag("")
                            ForEach(mics) { Text($0.name).tag($0.uid) }
                        }.labelsHidden().frame(width: 240)
                    }
                    Divider()
                    OptionRow(title: "Start and stop sounds", help: "A soft click when SilentType starts and stops listening.") {
                        Toggle("", isOn: binding(\.playSounds)).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Live preview", help: "Shows your words in the pill while you talk. The final text still uses the whole recording.") {
                        Toggle("", isOn: binding(\.liveDraft)).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Music while you dictate", help: "Only acts when something is playing. Pausing uses the play/pause key, so it works with Spotify, Music, YouTube and more.") {
                        Picker("", selection: Binding(get: { engine.settings.mediaAction }, set: { v in engine.update { $0.mediaAction = v } })) {
                            ForEach(MediaAction.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 200)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Camera", detail: "Used to learn and read your lips. On only while you dictate.")
                Card {
                    OptionRow(title: "Camera", help: "The Mac's built-in camera works best. iPhone cameras are never picked automatically.") {
                        Picker("", selection: Binding(get: { engine.settings.cameraID ?? "" },
                                                      set: { v in engine.update { $0.cameraID = v.isEmpty ? nil : v } })) {
                            Text("Built-in (automatic)").tag("")
                            ForEach(cameras) { Text($0.name).tag($0.id) }
                        }.labelsHidden().frame(width: 220)
                    }
                    Divider()
                    OptionRow(title: "Show the dictation pill", help: "A small pill at the bottom of the screen while you dictate.") {
                        Toggle("", isOn: binding(\.showPreview)).labelsHidden().toggleStyle(.switch)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Cleanup", detail: "Tidies punctuation, removes filler words and applies your vocabulary. Apple Intelligence and Ollama stay on this Mac; OpenAI and Anthropic send text only, with your key.")
                Card {
                    OptionRow(title: "Cleanup engine", help: engine.settings.cleanup.explanation) {
                        Picker("", selection: binding(\.cleanup)) {
                            ForEach(CleanupEngine.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 190)
                    }
                    if engine.settings.cleanup == .ollama {
                        Divider()
                        OptionRow(title: "Ollama model", help: ollamaModels.isEmpty ? "Ollama isn't running or has no models. SilentType never downloads one." : "Models you already have in Ollama on this Mac.") {
                            Picker("", selection: binding(\.ollamaModel)) {
                                ForEach(Array(Set(ollamaModels + [engine.settings.ollamaModel])).sorted(), id: \.self) { Text($0).tag($0) }
                            }.labelsHidden().frame(width: 220)
                        }
                    }
                    if engine.settings.cleanup == .openAI {
                        Divider()
                        OptionRow(title: "OpenAI API key", help: "Saved in your Mac's Keychain. Only the recognised text is sent.") {
                            KeyField(account: Keychain.openAI, provider: "OpenAI", settings: engine.settings)
                        }
                        Divider()
                        OptionRow(title: "OpenAI model", help: "Default gpt-6-luna, the fastest and cheapest.") {
                            TextField("", text: binding(\.openAIModel)).textFieldStyle(.roundedBorder).frame(width: 220)
                        }
                    }
                    if engine.settings.cleanup == .anthropic {
                        Divider()
                        OptionRow(title: "Anthropic API key", help: "Saved in your Mac's Keychain. Only the recognised text is sent.") {
                            KeyField(account: Keychain.anthropic, provider: "Anthropic", settings: engine.settings)
                        }
                        Divider()
                        OptionRow(title: "Claude model", help: "Default claude-haiku-5-5, the fastest Claude.") {
                            TextField("", text: binding(\.anthropicModel)).textFieldStyle(.roundedBorder).frame(width: 220)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "History", detail: "Your dictations, kept on this Mac so you can search them and fix mistakes.")
                Card {
                    OptionRow(title: "Keep history", help: "Turn off to keep nothing.") {
                        Toggle("", isOn: binding(\.saveHistory)).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Keep for", help: "Older dictations are deleted automatically.") {
                        Picker("", selection: binding(\.historyDays)) {
                            Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30); Text("Forever").tag(0)
                        }.labelsHidden().frame(width: 120)
                    }
                    Divider()
                    OptionRow(title: "Clear history", help: "Deletes every saved dictation.") {
                        Button("Clear", role: .destructive) { History.clear() }.buttonStyle(QuietButtonStyle())
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "General", detail: "How SilentType starts.")
                Card {
                    OptionRow(title: "Open at login", help: "Starts SilentType in the menu bar when you log in, so the shortcut always works.") {
                        Toggle("", isOn: binding(\.launchAtLogin)).labelsHidden().toggleStyle(.switch)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "AI agents", detail: "Let Claude or ChatGPT manage SilentType locally, like adding 200 words at once. They talk to the silenttype tool on this Mac.")
                Card {
                    OptionRow(title: "Claude Desktop", help: "Paste into Settings → Developer → Edit Config.") { copyButton("cd", AgentSetup.claudeDesktop) }
                    Divider()
                    OptionRow(title: "Claude Code", help: "Run in Terminal.") { copyButton("cc", AgentSetup.claudeCode) }
                    Divider()
                    OptionRow(title: "ChatGPT / Codex", help: "Run in Terminal.") { copyButton("cx", AgentSetup.codex) }
                    Divider()
                    OptionRow(title: "Command line", help: "Adds `silenttype` to your PATH.") { copyButton("tm", AgentSetup.terminal) }
                }
            }
        }
        .onAppear { cameras = Camera.devices(); mics = AudioDevices.inputs() }
        .task { ollamaModels = await OllamaCleanup.installedModels(settings: engine.settings) }
    }

    private func binding<T>(_ path: WritableKeyPath<SilentKit.Settings, T>) -> Binding<T> {
        Binding(get: { engine.settings[keyPath: path] }, set: { v in engine.update { $0[keyPath: path] = v } })
    }

    private func copyButton(_ id: String, _ text: String) -> some View {
        Button(copied == id ? "Copied" : "Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = id
        }
        .buttonStyle(QuietButtonStyle())
    }
}

/// Setup snippets for connecting AI assistants to the bundled `silenttype` tool.
enum AgentSetup {
    static var cliPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/silenttype").path }
    static var claudeDesktop: String {
        """
        {
          "mcpServers": {
            "silenttype": { "command": "\(cliPath)", "args": ["mcp"] }
          }
        }
        """
    }
    static var claudeCode: String { "claude mcp add --scope user silenttype -- \"\(cliPath)\" mcp" }
    static var codex: String { "codex mcp add silenttype -- \"\(cliPath)\" mcp" }
    static var terminal: String { "mkdir -p ~/.local/bin && ln -sf \"\(cliPath)\" ~/.local/bin/silenttype" }
}

/// A secure field that saves an API key straight to the Keychain.
struct KeyField: View {
    let account: String
    var provider = "this service"
    var settings: SilentKit.Settings? = nil
    var changed: () -> Void = {}
    @State private var text = ""
    @State private var saved = false
    @State private var testing = false
    @State private var result: (ok: Bool, text: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SecureField(saved ? "Key saved in Keychain. Paste a new one to replace it." : "Paste your \(provider) API key", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 200, maxWidth: 320)
                    .onSubmit(save)
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if saved {
                    if settings != nil {
                        Button(testing ? "Testing…" : "Test", action: test).disabled(testing)
                    }
                    Button("Remove", role: .destructive) {
                        Keychain.set(nil, for: account)
                        saved = false; result = nil; changed()
                    }
                }
            }
            .controlSize(.regular)
            .fixedSize(horizontal: false, vertical: true)
            if let result {
                Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(result.ok ? Theme.green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Stored in your Mac's Keychain. Only the recognised text is sent, never audio or video.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { saved = Keychain.get(account) != nil }
    }

    private func save() {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Keychain.set(key, for: account)
        text = ""
        saved = true
        changed()
        if settings != nil { test() }
    }

    private func test() {
        guard let settings else { return }
        testing = true; result = nil
        Task {
            let request = CleanupRequest(source: .speech, candidates: ["um so can you send me the deck by tomorrow"], words: [])
            do {
                let service: CleanupService? = account == Keychain.openAI ? OpenAICleanup(settings: settings) : AnthropicCleanup(settings: settings)
                guard let service else { throw CancellationError() }
                let reply = try await service.clean(request)
                result = (true, "Key works. Sample: “\(reply.prefix(60))”")
            } catch {
                let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                result = (false, "Didn't work: \(why)")
            }
            testing = false
        }
    }
}


// MARK: - Home extras

/// Words today, all time, speaking speed and time saved, with a button to transcribe a file.
struct StatsStrip: View {
    let stats: UsageStats
    let transcribe: () -> Void

    var body: some View {
        Card(padding: 16) {
            HStack(alignment: .center, spacing: 0) {
                stat("\(stats.today)", "words today")
                divider
                stat(stats.totalWords.formatted(), "words in total")
                divider
                stat(stats.wordsPerMinute > 0 ? "\(stats.wordsPerMinute)" : "—", "words a minute")
                divider
                stat(stats.minutesSaved > 0 ? "\(stats.minutesSaved) min" : "—", "saved vs typing")
                Spacer(minLength: 16)
                Button(action: transcribe) { Label("Transcribe a file…", systemImage: "waveform.badge.plus") }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Turn a voice memo or other audio file into text, on this Mac")
            }
        }
    }

    private var divider: some View { Divider().frame(height: 30).padding(.horizontal, 16) }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

/// A search box that matches the rest of the window.
struct SearchField: View {
    @Binding var text: String
    var prompt = "Search"
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Pick an audio file and get its text, transcribed on this Mac with your voice model.
struct FileTranscribeSheet: View {
    @ObservedObject var engine: DictationEngine
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var text = ""
    @State private var working = false
    @State private var error: String?
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Transcribe a file").font(.system(size: 17, weight: .semibold))
            Text("Voice memos, recordings and other audio files. Transcribed on this Mac; the file never leaves it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if text.isEmpty {
                VStack(spacing: 10) {
                    if working {
                        ProgressView().controlSize(.regular)
                        Text("Transcribing \(file?.lastPathComponent ?? "")…").foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(Theme.accent)
                        Text("Drop an audio file here").font(.system(size: 13, weight: .medium))
                        Button("Choose file…", action: choose).buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 180)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(targeted ? 0.08 : 0.03)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(Color.primary.opacity(0.2)))
                .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in run(url) } }
                    }
                    return true
                }
            } else {
                TextEditor(text: $text).font(.system(size: 13)).frame(minHeight: 200)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                if !text.isEmpty {
                    Button("Another file…") { text = ""; choose() }
                }
                Spacer()
                if !text.isEmpty {
                    Button("Save…", action: save)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { run(url) }
    }

    private func run(_ url: URL) {
        file = url; error = nil; working = true
        Task {
            do {
                let result = try await engine.transcribe(file: url)
                text = result.isEmpty ? "" : result
                if result.isEmpty { error = "No speech found in that file." }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ((file?.deletingPathExtension().lastPathComponent) ?? "Transcript") + ".txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}


/// Add or change a saved AI prompt, with the AI and model it uses.
struct PromptEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var instruction: String
    @State private var engine: CleanupEngine?
    @State private var model: String
    @State private var ollamaModels: [String] = []
    private let id: String
    private let settings: SilentKit.Settings
    private let onSave: (PromptPreset) -> Void

    private static let engines: [CleanupEngine] = [.appleIntelligence, .ollama, .openAI, .anthropic]

    init(preset: PromptPreset, settings: SilentKit.Settings, onSave: @escaping (PromptPreset) -> Void) {
        _name = State(initialValue: preset.name)
        _instruction = State(initialValue: preset.instruction)
        _engine = State(initialValue: preset.engine)
        _model = State(initialValue: preset.model ?? "")
        id = preset.id
        self.settings = settings
        self.onSave = onSave
    }

    private var defaultModel: String {
        switch engine {
        case .ollama: return settings.ollamaModel
        case .openAI: return settings.openAIModel
        case .anthropic: return settings.anthropicModel
        default: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(name.isEmpty ? "New prompt" : "Edit prompt").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.callout.weight(.medium))
                TextField("Make it concise", text: $name).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Instruction for the AI").font(.callout.weight(.medium))
                TextEditor(text: $instruction)
                    .font(.body)
                    .frame(height: 96)
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                Text("Say what to do with the dictated text, for example \u{201C}Turn it into a short bulleted list.\u{201D}")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("AI").font(.callout.weight(.medium)).gridColumnAlignment(.trailing)
                    Picker("", selection: $engine) {
                        Text("Same as Cleanup setting (\(settings.cleanup.label))").tag(CleanupEngine?.none)
                        Divider()
                        ForEach(Self.engines, id: \.self) { Text($0.label).tag(CleanupEngine?.some($0)) }
                    }
                    .labelsHidden()
                    .onChange(of: engine) { _, _ in model = "" }
                }
                if engine == .ollama {
                    GridRow {
                        Text("Model").font(.callout.weight(.medium))
                        Picker("", selection: $model) {
                            Text("Default (\(settings.ollamaModel))").tag("")
                            ForEach(ollamaModels, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                } else if engine == .openAI || engine == .anthropic {
                    GridRow {
                        Text("Model").font(.callout.weight(.medium))
                        TextField(defaultModel, text: $model).textFieldStyle(.roundedBorder)
                    }
                    GridRow(alignment: .top) {
                        Text("API key").font(.callout.weight(.medium)).padding(.top, 4)
                        KeyField(account: engine == .openAI ? Keychain.openAI : Keychain.anthropic,
                                 provider: engine == .openAI ? "OpenAI" : "Anthropic",
                                 settings: PromptPreset(name: name, instruction: instruction, engine: engine, model: model).applied(to: settings))
                    }
                }
            }
            if let engine {
                Text(engine.explanation + (engine == .openAI || engine == .anthropic ? " One key per service, shared by every prompt." : ""))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(PromptPreset(id: id, name: name.trimmingCharacters(in: .whitespaces),
                                        instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                                        engine: engine, model: model.trimmingCharacters(in: .whitespaces).isEmpty ? nil : model))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
        .task { ollamaModels = await OllamaCleanup.installedModels(settings: settings) }
    }
}
