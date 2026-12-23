import AppKit
import SilentKit
import SwiftUI

/// The main window: a sidebar with everything SilentType does.
struct MainWindow: View {
    enum Page: String, CaseIterable, Identifiable {
        case home, history, models, writing, vocabulary, settings, labs, learning, airpods
        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "Home"
            case .history: return "History"
            case .models: return "Models"
            case .learning: return "Lip learning"
            case .airpods: return "Motion learning"
            case .labs: return "Labs"
            case .vocabulary: return "Vocabulary"
            case .writing: return "Writing style"
            case .settings: return "Settings"
            }
        }

        var symbol: String {
            switch self {
            case .home: return "house"
            case .history: return "clock.arrow.circlepath"
            case .models: return "cpu"
            case .learning: return "mouth"
            case .airpods: return "airpodspro"
            case .labs: return "flask"
            case .vocabulary: return "character.book.closed"
            case .writing: return "text.alignleft"
            case .settings: return "gearshape"
            }
        }

        /// One line under the page title saying what the page is for.
        var subtitle: String? {
            switch self {
            case .history: return nil
            case .models: return nil
            case .writing: return "How SilentType formats and tidies what you say."
            case .vocabulary: return nil
            case .learning: return nil
            case .airpods: return nil
            case .labs: return "Experiments that aren't reliable yet. Voice dictation doesn't depend on them."
            case .settings: return nil
            case .home: return nil
            }
        }

        static let main: [Page] = [.home, .history, .models, .writing, .vocabulary, .settings, .labs]

        /// The sidebar row this page belongs to. Experiments open from Labs.
        var sidebar: Page { self == .learning || self == .airpods ? .labs : self }
    }

    @ObservedObject var engine: DictationEngine
    @State var page: Page = Page(rawValue: UserDefaults.standard.string(forKey: "debugPage") ?? "") ?? .home

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { page.sidebar }, set: { page = $0 })) {
                ForEach(Page.main) { p in
                    Label(p.title, systemImage: p.symbol)
                        .font(.system(size: 13, weight: page.sidebar == p ? .semibold : .regular))
                        .padding(.vertical, 2)
                        .tag(p)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                PrivacyBadge(cleanup: engine.settings.cleanup).padding(.horizontal, 10).padding(.bottom, 12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 260)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if page.sidebar != page {
                        Button { page = page.sidebar } label: { Label(page.sidebar.title, systemImage: "chevron.left") }
                            .buttonStyle(.link)
                    }
                    PageHeader(title: page.title, subtitle: page.subtitle)
                    switch page {
                    case .home: HomePage(engine: engine, go: { page = $0 })
                    case .history: HistoryPage(engine: engine)
                    case .models: ModelsPage(engine: engine)
                    case .learning: LearningPage(engine: engine)
                    case .airpods: AirPodsPage(engine: engine)
                    case .labs: LabsPage(engine: engine, go: { page = $0 })
                    case .vocabulary: VocabularyView(embedded: true)
                    case .writing: WritingPage(engine: engine)
                    case .settings: SettingsPage(engine: engine, go: { page = $0 })
                    }
                }
                .padding(.horizontal, Space.xxl)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Each page draws its own title, so the toolbar above it stays empty and seamless.
            .toolbarBackground(.hidden, for: .windowToolbar)
            .modifier(HideWindowTitle())
        }
        .tint(Theme.violet)
        .frame(minWidth: 860, minHeight: 600)
        .onReceive(NotificationCenter.default.publisher(for: .openMainPage)) { note in
            if let raw = note.object as? String, let p = Page(rawValue: raw) { page = p }
        }
    }
}

/// Always visible: the promise that nothing leaves the Mac.
struct PrivacyBadge: View {
    let cleanup: CleanupEngine

    private var cloud: String? {
        switch cleanup {
        case .openAI: return Keychain.get(Keychain.openAI) != nil ? "OpenAI" : nil
        case .anthropic: return Keychain.get(Keychain.anthropic) != nil ? "Anthropic" : nil
        default: return nil
        }
    }

    var body: some View {
        let color = cloud == nil ? Theme.green : Theme.amber
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: cloud == nil ? "lock.shield.fill" : "cloud.fill")
                .font(.system(size: 11))
                .foregroundStyle(color)
            Text(cloud.map { "Voice, video and lips stay on this Mac. Cleanup text goes to \($0)." } ?? "Your voice, video and lip data stay on this Mac.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Shown when macOS won't let SilentType press ⌘V (macOS 27.3 keeps this as its own grant).
struct PasteBlockedBanner: View {
    var body: some View {
        if AXIsProcessTrusted() && !Typer.canPostKeys {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber).font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text("macOS isn't letting SilentType paste").font(.headline)
                    Text("Your words are copied, so ⌘V works. To paste by itself: open System Settings → Privacy & Security → System & App Protection Override, turn SilentType on for all apps, then restart SilentType.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("Open System Settings") {
                            _ = CGRequestPostEventAccess()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Restart SilentType") { Permission.relaunch() }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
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
        VStack(alignment: .leading, spacing: Space.xl) {
            PasteBlockedBanner()
            StatsStrip(stats: engine.stats, transcribe: { showFile = true })

            if engine.settings.silentLab { SilentSwitch(engine: engine) }

            Card {
                HStack(spacing: 12) {
                    Image(systemName: "keyboard").font(.title2).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LocalizedStringKey(engine.settings.keyMode.hint("**\(engine.settings.dictationKeyLabel)**")))
                        Text(shortcutLine).font(.caption).foregroundStyle(.secondary)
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

            Button("See all history") { go(.history) }.buttonStyle(QuietButtonStyle())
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

    private var shortcutLine: String {
        var parts: [String] = []
        if let raw = engine.settings.rawShortcut { parts.append("\(raw.label) dictates without cleanup") }
        if let second = engine.settings.secondLanguage, let c = engine.settings.secondLanguageShortcut {
            parts.append("\(c.label) dictates in \(Languages.name(second))")
        }
        if let p = engine.settings.pasteLastShortcut { parts.append("\(p.label) pastes the last dictation again") }
        parts.append("Esc cancels")
        return parts.joined(separator: " · ")
    }

    private func saveFix() {
        engine.correctLast(to: fix)
        fix = ""
    }
}

// MARK: - History

struct HistoryPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var search = ""
    @State private var historyVersion = 0
    @State private var selected: SilentKit.Dictation?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                Text(engine.settings.historyDays == 0 ? "Kept on this Mac. Click one to see what you said next to what was typed." : "Kept on this Mac for \(engine.settings.historyDays) days. Click one to see what you said next to what was typed.")
                    .font(Typo.body).foregroundStyle(.secondary)
                    .padding(.top, -(Space.xl - Space.xs))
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
                ForEach(Array(items.prefix(100).enumerated()), id: \.offset) { _, d in
                    Button {
                        selected = d
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(d.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            if d.fellBack == true || d.cleanupProblem != nil {
                                Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.amber)
                                    .help(d.cleanupProblem ?? "Typed without cleanup")
                            }
                            if let id = d.clipID, ClipStore.hasClip(id) {
                                Image(systemName: "mouth").font(.caption).foregroundStyle(.secondary).help("Mouth clip saved for lip learning")
                                if ClipStore.hasMotion(id) {
                                    Image(systemName: "airpodspro").font(.caption).foregroundStyle(.secondary).help("AirPods motion saved too")
                                }
                            }
                            Text(d.app ?? "").font(.caption).foregroundStyle(.secondary)
                            Text(d.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Compare…") { selected = d }
                        Button("Copy") { copy(d.text) }
                        Button("Copy original") { copy(d.raw.first ?? d.text) }
                        Divider()
                        Button("Delete", role: .destructive) { History.delete(date: d.date); historyVersion += 1 }
                    }
                    Divider()
                }
            }
        }
        .sheet(item: Binding(get: { selected.map(IdentifiedDictation.init) }, set: { selected = $0?.d })) { item in
            DictationCompare(d: item.d, close: { selected = nil },
                             delete: { History.delete(date: item.d.date); historyVersion += 1; selected = nil })
        }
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
}

/// A ring filled to the share of words read right from your lips. It shows the measured score and
/// not how many dictations are saved, because no number of dictations promises a certain score.
struct ReadinessRing: View {
    let accuracy: Double?
    var size: CGFloat = 110

    var body: some View {
        let line = size / 11
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: line)
            Circle().trim(from: 0, to: min(1, accuracy ?? 0))
                .stroke(Theme.accentDiagonal, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(accuracy.map(LipPercent.text) ?? "\u{2013}")
                    .font(.system(size: size * (size < 60 ? 0.27 : 0.24), weight: .bold, design: .rounded)).monospacedDigit()
                if size >= 100 { Text(accuracy == nil ? "not checked" : "read right").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accuracy.map { "\(LipPercent.text($0)) of words read right from your lips" } ?? "Lip reading not checked yet")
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

// MARK: - Labs

/// The Voice or Silent switch, shown on Home and in Labs once the Silent mode experiment is on.
struct SilentSwitch: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionTitle(title: "How you dictate", detail: engine.settings.inputMode.explanation)
            Picker("", selection: Binding(get: { engine.settings.inputMode }, set: { m in engine.update { $0.inputMode = m } })) {
                ForEach(InputMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 240)
        }
    }
}

/// Everything about lips and motion lives here until a test on silent sentences shows it works.
struct LabsPage: View {
    @ObservedObject var engine: DictationEngine
    let go: (MainWindow.Page) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionTitle(title: "Silent mode", detail: "Mouth your words without a sound and the camera reads your lips. English only.")
                Card(rows: true) {
                    OptionRow(title: "Silent mode", help: silentHelp) {
                        Toggle("", isOn: Binding(get: { engine.settings.silentLab }, set: { v in engine.update { $0.silentLab = v } }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                    if engine.settings.silentLab {
                        Divider()
                        OptionRow(title: "Second lip reader", help: secondReaderHelp) { secondReader }
                    }
                    Divider()
                    OptionRow(title: "Lip learning", help: "Your score, reading practice, and tuning the lip model to you. \(engine.settings.learnLips ? "Learning while you dictate by voice" : "Learning is off"), \(engine.clipCount) clip\(engine.clipCount == 1 ? "" : "s") saved.") {
                        Button("Open") { go(.learning) }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
            if engine.settings.silentLab { SilentSwitch(engine: engine) }
            VStack(alignment: .leading, spacing: Space.s) {
                SectionTitle(title: "AirPods motion", detail: "Records how AirPods move while you talk. SilentType can't read words from it.")
                Card(rows: true) {
                    OptionRow(title: "Motion learning", help: "See live motion and choose whether to record it.") {
                        Button("Open") { go(.airpods) }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
        .onAppear { engine.refreshLearning() }
    }

    private var secondReaderHelp: String {
        if let problem = engine.secondReaderProblem { return problem }
        let about = "FLARE reads your whole face next to the main lip reader, and SilentType types the sentence both find most likely. On test recordings of three other people it raised words read right from 68% to 76%. Silent mode takes longer to answer."
        return engine.readsFace ? about + " New clips also keep a small grey picture of your face, on this Mac only." : about
    }

    @ViewBuilder private var secondReader: some View {
        if let p = engine.secondReaderDownload {
            HStack(spacing: 8) {
                ProgressView(value: p).frame(width: 100)
                Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        } else if engine.secondReaderInstalled {
            Toggle("", isOn: Binding(get: { engine.settings.secondLipReader }, set: { v in engine.update { $0.secondLipReader = v } }))
                .labelsHidden().toggleStyle(.switch)
        } else {
            Button("Download \(LipModelPackage.second.sizeMB) MB") { engine.downloadSecondReader() }
                .buttonStyle(QuietButtonStyle())
                .disabled(!engine.lipModelReady)
                .help(engine.lipModelReady ? "" : "Download the main lip model in Models first.")
        }
    }

    private var silentHelp: String {
        if let check = engine.learning.silentCheck {
            return "Reads \(LipPercent.text(check.wordAccuracy)) of your words right when you make no sound, before cleanup. Adds a Voice or Silent switch to Home and the menu bar."
        }
        if let spoken = engine.learning.latest {
            return "Not measured without sound yet. When you speak aloud it reads \(LipPercent.text(spoken.wordAccuracy)) of your words from your lips, and silence is usually harder. Adds a Voice or Silent switch to Home and the menu bar."
        }
        return "Expect many mistakes. Adds a Voice or Silent switch to Home and the menu bar."
    }
}

// MARK: - Lip learning

struct LearningPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var confirmDelete = false

    private var tuned: Bool { engine.learning.adapterInstalled }
    @State private var untilCheck = 0
    @State private var untilSilentCheck = SilentCheck.minimum

    private func checkedOn(_ check: LipReadiness) -> String {
        guard let n = check.tested else { return "your last \(min(20, check.clips)) dictations" }
        return n == 1 ? "1 dictation" : "\(n) dictations"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(spacing: 20) {
                ReadinessRing(accuracy: engine.learning.silentAccuracy)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(engine.clipCount) dictation\(engine.clipCount == 1 ? "" : "s") collected").font(.title2.bold())
                    Text("When you dictate by voice with Learn my lips on, SilentType keeps a small grey picture of your mouth with what you said, and of your face too while the second lip reader is on. These are the lessons it learns your lips from. More of them help, but how far it gets differs from person to person, so go by the score. Audio is never kept.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            LipModelCard(engine: engine)

            PracticeCard(engine: engine)

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("How well it reads your lips").font(.headline)
                    if let latest = engine.learning.latest {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(LipPercent.text(latest.wordAccuracy)).font(.system(size: 34, weight: .bold, design: .rounded))
                            Text("of your words read right from lips alone, with no sound and before cleanup. Checked \(latest.date.formatted(.relative(presentation: .named))) on \(checkedOn(latest)).")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        AccuracyChart(points: engine.learning.history).frame(height: 150)
                        Label(tuned
                              ? "Each bar is one check, always on sentences the model never learned from. The sentences change each time, so small ups and downs are normal."
                              : "Each bar is one check of the general model on your latest 20 sentences. The sentences change each time, so the score moves up and down a little (like 8% then 4%). It won't climb properly until you tune it to your lips.",
                              systemImage: "info.circle")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Not measured yet. It checks itself every 10 dictations, or you can check now.").foregroundStyle(.secondary)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("When you make no sound").font(Typo.body.weight(.semibold))
                        Text(silentScore).font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button(engine.checkingLips ? "Checking…" : "Check now") { engine.checkLipReadiness() }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(engine.checkingLips || engine.clipCount == 0 || !engine.lipModelReady || (untilCheck > 0 && untilSilentCheck > 0))
                        if !engine.lipModelReady {
                            Text("Download the lip model in Models to check.").font(.caption).foregroundStyle(.secondary)
                        } else if untilCheck > 0 {
                            Text("\(untilCheck) more dictation\(untilCheck == 1 ? "" : "s") needed, so it's checked on sentences it hasn't learned.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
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
        .onAppear { engine.refreshLearning(); countUntilCheck() }
        .onChange(of: engine.clipCount) { countUntilCheck() }
        .onChange(of: engine.learning) { countUntilCheck() }
        .confirmationDialog("Delete all lip clips?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { engine.deleteLipData() }
        } message: {
            Text("SilentType will start learning your lips from zero. This can't be undone.")
        }
    }

    private func countUntilCheck() {
        untilCheck = engine.clipsUntilCheck
        untilSilentCheck = engine.silentReadingsUntilCheck
    }

    private var silentScore: String {
        if let check = engine.learning.silentCheck {
            return "\(LipPercent.text(check.wordAccuracy)) of your words read right, checked \(check.date.formatted(.relative(presentation: .named))) on \(check.tested) silent readings it never learned from. This is the score to go by before you switch to Silent."
        }
        if untilSilentCheck == 0 { return "Not measured yet. Press Check now." }
        return "Not measured yet. Lips move differently in silence, so the score above can be too hopeful. Do some reading practice with Silently picked to find out."
    }

    private var silentAdvice: String {
        guard let acc = engine.learning.silentAccuracy else {
            return "Wait for a score before you rely on Silent mode. There's no set number of dictations that makes it ready; the score shows how much it gets right."
        }
        if engine.learning.silentCheck == nil && acc >= 0.5 {
            return "It reads \(LipPercent.text(acc)) of your words when you speak aloud. Silent reading is usually harder, so do some silent practice to see your real score. You can still try Silent any time."
        }
        let pct = Int((acc * 100).rounded())
        switch acc {
        case ..<0.5: return "Not ready yet. At \(pct)% it misses more than half of your words, and cleanup can't make up for that. Keep dictating by voice."
        case ..<0.8: return "At \(pct)% expect mistakes in most sentences. Fine for short notes you'll check, but not yet a replacement for your voice."
        default: return "At \(pct)% SilentType reads most of what you mouth. Check what it types, and switch whenever you like."
        }
    }
}

/// Tune the lip model to you, see how it's going, and what the last tuning changed.
struct LipModelCard: View {
    @ObservedObject var engine: DictationEngine
    @State private var plan = TuningPlan(clips: [])
    @State private var newClips = 0
    @State private var auto = AutoTuning.Status.off

    private var tuned: Bool { engine.learning.adapterInstalled }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Lip model").font(.headline)
                    StatusChip(text: tuned ? "Tuned to you" : "Not tuned to you yet", color: tuned ? Theme.green : Theme.amber)
                }
                Text(summary).fixedSize(horizontal: false, vertical: true)
                if let result = engine.learning.lastTuning { TuningComparison(result: result) }
                if let p = engine.tuning {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: p.done)
                        HStack {
                            Text(p.step).font(Typo.help).foregroundStyle(.secondary)
                            Spacer()
                            Button("Stop") { engine.cancelTuning() }.buttonStyle(QuietButtonStyle())
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        Button(tuned ? "Tune again" : "Tune to my lips") { engine.tuneLips() }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(!plan.ready || !engine.lipModelReady)
                        Text(hint).font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let problem = engine.tuningProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(Typo.help).foregroundStyle(Theme.amber)
                }
                Divider()
                OptionRow(title: "Tune automatically", help: autoHelp) {
                    Toggle("", isOn: Binding(get: { engine.settings.autoTune }, set: { v in engine.update { $0.autoTune = v } }))
                        .labelsHidden().toggleStyle(.switch)
                        .disabled(!engine.settings.learnLips)
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in refresh() }
        .onChange(of: engine.settings) { refresh() }
        .onChange(of: engine.clipCount) { refresh() }
        .onChange(of: engine.learning) { refresh() }
    }

    private func refresh() {
        let clips = ClipStore.all()
        plan = TuningPlan(clips: clips)
        newClips = max(0, clips.filter(\.readable).count - engine.learning.lastTrainedClipCount)
        auto = engine.autoTuning
    }

    private var autoHelp: String {
        if !engine.settings.learnLips { return "Turn on Learn my lips to use this." }
        let what = "Every 24 hours, if there's something new to learn from. The new model is used only if it reads you better."
        if engine.tuning != nil { return what }
        switch auto {
        case .off: return what
        case .waiting(let date):
            return what + " Next: after \(date.formatted(.dateTime.weekday(.abbreviated).hour().minute())), when your Mac is plugged in and you aren't dictating."
        case .needsDictations: return what + " Starts once you've saved enough dictations."
        case .nothingNew: return what + " Waiting for new dictations or practice."
        case .needsPower: return what + " Due now: starts when your Mac is plugged in."
        case .inUse: return what + " Due now: starts when you haven't dictated for 10 minutes."
        case .ready: return what + (engine.lipModelReady ? " Due now: starts in a few minutes." : " Download the lip model in Models first.")
        }
    }

    private var summary: String {
        guard tuned else {
            return "It's still the general lip model, which has never seen your face. Tuning teaches it how your mouth moves, using the dictations and practice saved on this Mac."
        }
        let since = newClips == 0 ? "" : newClips == 1 ? " You've added 1 more since." : " You've added \(newClips) more since."
        return "Tuned when you had \(engine.learning.lastTrainedClipCount) dictations.\(since)"
    }

    private var hint: String {
        if !engine.lipModelReady { return "Download the lip model in Models first." }
        if !plan.ready {
            let more = max(TuningPlan.minimumTraining - plan.train.count, (TuningPlan.minimumTest - plan.test.count) * 4)
            return "About \(more) more dictation\(more == 1 ? "" : "s") needed."
        }
        return "Takes a few minutes and stays on this Mac. You can keep dictating."
    }
}

/// The last tuning's scores, all on the same sentences, which none of the models learned from.
struct TuningComparison: View {
    let result: TuningResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("General model", result.general, Theme.violet.opacity(0.55))
            row("Tuned to you", result.tuned, Theme.accentDiagonal)
            Text(note).font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ name: String, _ value: Double, _ fill: some ShapeStyle) -> some View {
        HStack(spacing: 10) {
            Text(name).font(Typo.help).frame(width: 100, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Capsule().fill(fill).frame(width: max(4, geo.size.width * min(1, value)))
                }
            }
            .frame(height: 8)
            Text(LipPercent.text(value)).font(Typo.help.weight(.semibold)).monospacedDigit().frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var note: String {
        let when = result.date.formatted(.relative(presentation: .named))
        var text = "Words read right from lips alone, on the same \(result.sentences) of your dictations. Neither model learned from them. Tuned \(when) on \(result.learnedFrom) others."
        if let previous = result.previous, let now = result.tunedOnSame {
            text += " On the ones your previous model hadn't learned from either, it got \(LipPercent.text(previous)) and this one \(LipPercent.text(now))."
        }
        if let silent = result.silent {
            text += " On \(silent.sentences) silent readings, the general model got \(LipPercent.text(silent.general)) and the new one \(LipPercent.text(silent.tuned))."
        }
        if !result.kept { text += " The new model wasn't better, so SilentType kept the one you had." }
        return text
    }
}

/// One bar per lip check: the score on top, how many dictations you had under it.
/// Bars, grid lines and axis labels all share one scale, so a 25% bar ends on the 25% line.
struct AccuracyChart: View {
    let points: [LipReadiness]
    /// Room above the top line for the score of a bar that reaches it.
    private let headroom: CGFloat = 16

    var body: some View {
        let shown = Array(points.suffix(12))
        // Zoom the scale so low scores are readable: the top is 10, 25, 50 or 100%.
        let top = [0.10, 0.25, 0.5, 1.0].first { $0 >= (shown.map(\.wordAccuracy).max() ?? 0) } ?? 1.0
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let plot = max(1, geo.size.height - headroom)
                ZStack(alignment: .bottomLeading) {
                    ForEach([0, 0.5, 1.0], id: \.self) { step in
                        HStack(spacing: 6) {
                            Text(axisLabel(top * step))
                                .font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
                                .frame(width: 30, alignment: .trailing)
                            Rectangle().fill(Color.primary.opacity(step == 0.5 ? 0.07 : 0.12)).frame(height: 1)
                        }
                        // A zero-height row keeps the line, not the label's bottom edge, on the value.
                        .frame(height: 0)
                        .offset(y: -plot * step)
                    }
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, p in
                            RoundedRectangle(cornerRadius: 4)
                                .fill(p.adapter ? AnyShapeStyle(Theme.accentDiagonal) : AnyShapeStyle(Theme.violet.opacity(0.55)))
                                .frame(width: 26, height: max(3, plot * min(1, p.wordAccuracy / top)))
                                .overlay(alignment: .top) {
                                    Text(LipPercent.text(p.wordAccuracy))
                                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                        .fixedSize().frame(height: 13).offset(y: -15)
                                }
                                .help("\(p.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(p.clips) dictations · \(p.adapter ? "tuned model" : "general model")")
                        }
                    }
                    .padding(.leading, 42)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            }
            HStack(alignment: .top, spacing: 6) {
                Color.clear.frame(width: 30, height: 1)
                HStack(spacing: 10) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, p in
                        Text("\(p.clips)").font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit().frame(width: 26)
                    }
                }
                .padding(.horizontal, 6)
            }
            HStack(spacing: 6) {
                Color.clear.frame(width: 30, height: 1)
                Text("Dictations collected at each check").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.violet.opacity(0.55)).frame(width: 10, height: 8)
                    Text("General model").font(.system(size: 10)).foregroundStyle(.secondary)
                    RoundedRectangle(cornerRadius: 2).fill(Theme.accentDiagonal).frame(width: 10, height: 8).padding(.leading, 6)
                    Text("Tuned to you").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func axisLabel(_ value: Double) -> String {
        let pct = value * 100
        return pct == pct.rounded() ? "\(Int(pct))%" : String(format: "%.1f%%", pct)
    }
}

// MARK: - Writing style

struct WritingPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var running: [NSRunningApplication] = []
    @State private var editing: PromptPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Screen context", detail: "Reads the app, the window title and the text around your cursor when you start dictating, so names are spelled right and replies fit. Read on this Mac only: never stored, and never sent to cloud cleanup.")
                Card(rows: true) {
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
                Card(rows: true) {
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
                    SectionTitle(title: "AI prompts", detail: "Saved instructions for the AI, like \u{201C}Make it concise\u{201D}. Pick one as the default or per app, or give it a shortcut and a language of its own. S1-mini only tidies, so when a prompt asks for more, Apple Intelligence runs it.")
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
                                    if let l = preset.language, engine.settings.languages.contains(l) {
                                        Text("In \(Languages.name(l))").font(.caption2.weight(.medium)).foregroundStyle(.tint)
                                    }
                                }
                                Spacer(minLength: 12)
                                if let c = preset.shortcut { Keycap(text: c.label).help("Press to dictate with this prompt") }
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

            PerAppModes(engine: engine)
        }
        .onAppear { running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }
        .sheet(item: $editing) { preset in
            PromptEditor(preset: preset, settings: engine.settings, engine: engine) { saved in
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
    enum Tab: String, CaseIterable, Identifiable {
        case general = "General", shortcuts = "Shortcuts", audio = "Audio", overlay = "Pill", privacy = "Privacy", agents = "Agents"
        var id: String { rawValue }
    }

    @ObservedObject var engine: DictationEngine
    var go: (MainWindow.Page) -> Void = { _ in }
    @State private var tab: Tab = Tab(rawValue: UserDefaults.standard.string(forKey: "debugSettingsTab") ?? "") ?? .general
    @State private var cameras: [Camera.Device] = []
    @State private var mics: [AudioDevices.Input] = []
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            PageTabs(items: Tab.allCases.map { ($0.rawValue, $0) }, selection: $tab)
                .padding(.top, -Space.s)

            switch tab {
            case .general: generalTab
            case .shortcuts: shortcutsTab
            case .audio: audioTab
            case .overlay: overlayTab
            case .privacy: privacyTab
            case .agents: agentsTab
            }
        }
        .onAppear { cameras = Camera.devices(); mics = AudioDevices.inputs() }
    }

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            PasteBlockedBanner()
            LanguagesSection(engine: engine)
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Startup", detail: "How SilentType starts.")
                Card(rows: true) {
                    OptionRow(title: "Open at login", help: "Starts SilentType in the menu bar when you log in, so the shortcut always works.") {
                        Toggle("", isOn: binding(\.launchAtLogin)).labelsHidden().toggleStyle(.switch)
                    }
                }
            }
        }
    }

    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Dictate", detail: engine.settings.keyMode.hint("the key"))
                Card(rows: true) {
                    OptionRow(title: "Dictation key", help: "A key on its own, so you can hold it. Pick one you don't use for anything else, or choose Custom key… and press any modifier or F-key.") {
                        Picker("", selection: binding(\.dictationKey)) {
                            ForEach(DictationKey.allCases.filter { $0 != .custom }, id: \.self) { Text($0.label).tag($0) }
                            Divider()
                            Text(DictationKey.custom.label).tag(DictationKey.custom)
                        }.labelsHidden().frame(width: 190)
                    }
                    if engine.settings.dictationKey == .custom {
                        Divider()
                        OptionRow(title: "Custom key", help: "Click, then press the key you want to hold. Modifier keys (like Right Shift) and F13–F20 work best.") {
                            HoldKeyRecorder(engine: engine, value: engine.settings.customKey) { v in engine.update { $0.customKey = v } }
                        }
                    }
                    Divider()
                    OptionRow(title: "Key works as", help: "Hold or tap lets you do either. Hold to talk stops when you let go. Tap starts and stops with each press.") {
                        Picker("", selection: binding(\.keyMode)) {
                            ForEach(KeyMode.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 190)
                    }
                    Divider()
                    OptionRow(title: "Dictate without cleanup", help: "Press once to start, again to finish. Types exactly what you said, with no AI.") {
                        ShortcutRecorder(engine: engine, name: "dictate without cleanup", value: engine.settings.rawShortcut,
                                         others: others(except: "dictate without cleanup")) { v in engine.update { $0.rawShortcut = v } }
                    }
                    if let second = engine.settings.secondLanguage {
                        Divider()
                        let name = "dictate in \(Languages.name(second))"
                        OptionRow(title: "Dictate in \(Languages.name(second))", help: "Press once to start, again to finish. Listens in \(Languages.name(second)) in any app. The dictation key keeps using each app's language.") {
                            ShortcutRecorder(engine: engine, name: name, value: engine.settings.secondLanguageShortcut,
                                             others: others(except: name)) { v in engine.update { $0.secondLanguageShortcut = v } }
                        }
                    }
                }
                let promptKeys = engine.settings.prompts.filter { $0.shortcut != nil }
                Text(promptKeys.isEmpty
                     ? "AI prompts can have their own shortcut and language too. Set them in Writing style \u{203A} AI prompts."
                     : "Prompt shortcuts: " + promptKeys.map { "\($0.shortcut!.label) \($0.name)" }.joined(separator: " \u{00B7} ") + ". Change them in Writing style \u{203A} AI prompts.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "More shortcuts", detail: "These work in any app.")
                Card(rows: true) {
                    OptionRow(title: "Paste last dictation", help: "Types your last dictation again, for when it landed in the wrong place.") {
                        ShortcutRecorder(engine: engine, name: "paste last", value: engine.settings.pasteLastShortcut,
                                         others: others(except: "paste last")) { v in engine.update { $0.pasteLastShortcut = v } }
                    }
                    Divider()
                    OptionRow(title: "Cancel", help: "Stops listening and types nothing.") { Keycap(text: "Esc") }
                    Divider()
                    OptionRow(title: "Also keep dictation on clipboard", help: "Off: after pasting, SilentType puts back whatever you had copied. On: each dictation stays on the clipboard too. If pasting can't happen, the dictation is always left there so ⌘V works.") {
                        Toggle("", isOn: binding(\.keepOnClipboard)).labelsHidden().toggleStyle(.switch)
                    }
                }
            }
        }
    }

    private var audioTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Microphone and sounds", detail: "Where SilentType listens, and how it lets you know.")
                Card(rows: true) {
                    MicOrderList(engine: engine)
                    Divider()
                    OptionRow(title: "Start and stop sounds", help: "A soft click when SilentType starts and stops listening.") {
                        Toggle("", isOn: binding(\.playSounds)).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Music while you dictate", help: "Only acts when something is playing, and only resumes what it paused. Works with Music, Spotify and other players that show in Now Playing. Never starts music.") {
                        Picker("", selection: Binding(get: { engine.settings.mediaAction }, set: { v in engine.update { $0.mediaAction = v } })) {
                            ForEach(MediaAction.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 200)
                    }
                }
            }


            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Camera", detail: "Only used by the lip reading experiments in Labs, and only while you dictate.")
                Card(rows: true) {
                    OptionRow(title: "Camera", help: "The Mac's built-in camera works best. iPhone cameras are never picked automatically.") {
                        Picker("", selection: Binding(get: { engine.settings.cameraID ?? "" },
                                                      set: { v in engine.update { $0.cameraID = v.isEmpty ? nil : v } })) {
                            Text("Built-in (automatic)").tag("")
                            ForEach(cameras) { Text($0.name).tag($0.id) }
                        }.labelsHidden().frame(width: 220)
                    }
                }
            }

        }
    }

    private var overlayTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Dictation pill", detail: "The small pill that shows while you dictate.")
                Card(rows: true) {
                    OptionRow(title: "Show the dictation pill", help: "Shows that SilentType is listening, then what it typed.") {
                        Toggle("", isOn: binding(\.showPreview)).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Live preview", help: "Shows your words in the pill while you talk or mouth them. The final text still uses the whole recording.") {
                        Toggle("", isOn: binding(\.liveDraft)).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    OptionRow(title: "Position", help: "Move it to the top if it covers the box you're typing in.") {
                        Picker("", selection: binding(\.pillPosition)) {
                            ForEach(PillPosition.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 220)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Style", detail: "Pick how the pill looks. Camera shows your live mouth picture so you can see the camera is on.")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(PillStyle.allCases, id: \.self) { style in
                        PillStyleCard(style: style, selected: engine.settings.pillStyle == style,
                                      keyLabel: engine.settings.dictationKeyLabel) {
                            engine.update { $0.pillStyle = style }
                        }
                    }
                }
            }
        }
    }

    private var privacyTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "History", detail: "Your dictations, kept on this Mac so you can search them and fix mistakes.")
                Card(rows: true) {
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
                SectionTitle(title: "Lip data", detail: "Short mouth clips from your dictations, and face clips while the second lip reader is on. Used only to learn your lips and kept on this Mac.")
                Card(rows: true) {
                    OptionRow(title: "\(engine.clipCount) clips saved", help: "See accuracy, turn learning off or delete clips in Labs › Lip learning.") {
                        Button("Manage…") { go(.learning) }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
    }

    private var agentsTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "AI agents", detail: "Let Claude or ChatGPT manage SilentType locally, like adding 200 words at once. They talk to the silenttype tool on this Mac.")
                Card(rows: true) {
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
    }

    /// Every other SilentType shortcut, to check a new one for clashes.
    private func others(except name: String) -> [String: KeyCombo?] {
        engine.settings.namedShortcuts.filter { $0.key != name }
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
                Text("Stored in your Mac's Keychain. Only the recognised text and your vocabulary are sent, never audio, video or your screen.")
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
    @State private var language: String?
    @State private var shortcut: KeyCombo?
    @State private var ollamaModels: [String] = []
    @State private var otherModel = false
    @State private var hasKey = false
    private let id: String
    private let settings: SilentKit.Settings
    private let onSave: (PromptPreset) -> Void

    private static let engines: [CleanupEngine] = [.appleIntelligence, .ollama, .openAI, .anthropic]

    private var dictation: DictationEngine?

    init(preset: PromptPreset, settings: SilentKit.Settings, engine dictation: DictationEngine? = nil, onSave: @escaping (PromptPreset) -> Void) {
        self.dictation = dictation
        _name = State(initialValue: preset.name)
        _instruction = State(initialValue: preset.instruction)
        _engine = State(initialValue: preset.engine)
        _model = State(initialValue: preset.model ?? "")
        _language = State(initialValue: preset.language.flatMap { settings.languages.contains($0) ? $0 : nil })
        _shortcut = State(initialValue: preset.shortcut)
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
            if let dictation, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                TryItBox(engine: dictation, style: .standard,
                         preset: PromptPreset(id: id, name: name, instruction: instruction, engine: engine,
                                              model: model.trimmingCharacters(in: .whitespaces).isEmpty ? nil : model))
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if let dictation {
                    GridRow {
                        Text("Shortcut").font(.callout.weight(.medium)).gridColumnAlignment(.trailing)
                        HStack {
                            ShortcutRecorder(engine: dictation, name: "\u{201C}\(name)\u{201D} prompt", value: shortcut,
                                             others: settings.namedShortcuts.filter { $0.key != "\u{201C}\(name)\u{201D} prompt" }) { shortcut = $0 }
                            Spacer()
                        }
                    }
                }
                if settings.languages.count > 1 {
                    GridRow {
                        Text("Language").font(.callout.weight(.medium))
                        Picker("", selection: $language) {
                            Text("Same as the app").tag(String?.none)
                            Divider()
                            ForEach(settings.languages, id: \.self) { Text(Languages.name($0)).tag(String?.some($0)) }
                        }
                        .labelsHidden()
                    }
                }
                GridRow {
                    Text("AI").font(.callout.weight(.medium)).gridColumnAlignment(.trailing)
                    Picker("", selection: $engine) {
                        Text("Same as Cleanup setting (\(settings.cleanup.label))").tag(CleanupEngine?.none)
                        Divider()
                        ForEach(Self.engines, id: \.self) { Text($0.label).tag(CleanupEngine?.some($0)) }
                    }
                    .labelsHidden()
                    .onChange(of: engine) { _, _ in model = ""; otherModel = false; refreshKey() }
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
                } else if let cloud = engine, cloud == .openAI || cloud == .anthropic {
                    GridRow {
                        Text("Model").font(.callout.weight(.medium))
                        HStack {
                            Picker("", selection: Binding(
                                get: { otherModel ? "\u{1}other" : model },
                                set: { v in
                                    if v == "\u{1}other" { otherModel = true } else { otherModel = false; model = v }
                                })) {
                                Text("Default (\(defaultModel))").tag("")
                                Divider()
                                ForEach(CloudModels.list(for: cloud).filter { $0 != defaultModel }, id: \.self) { Text($0).tag($0) }
                                Divider()
                                Text("Other\u{2026}").tag("\u{1}other")
                            }
                            .labelsHidden()
                            if otherModel {
                                TextField("Model name", text: $model).textFieldStyle(.roundedBorder).frame(width: 170)
                            }
                        }
                    }
                    if !hasKey {
                        GridRow {
                            Text("API key").font(.callout.weight(.medium))
                            HStack(spacing: 6) {
                                Text("No \(cloud == .openAI ? "OpenAI" : "Anthropic") key yet.").foregroundStyle(.secondary)
                                Button("Add key in Models \u{203A}") {
                                    dismiss()
                                    NotificationCenter.default.post(name: .openMainPage, object: MainWindow.Page.models.rawValue)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                        NotificationCenter.default.post(name: .openModelsSection, object: "cleanup")
                                    }
                                }
                                .buttonStyle(.link)
                            }
                        }
                    }
                }
            }
            if let engine {
                Text(engine.explanation + (engine == .openAI || engine == .anthropic ? " Keys live in Models \u{203A} AI cleanup, one per service, shared by every prompt." : ""))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if dictation != nil {
                Text("With a shortcut, press it once to start and again to finish: SilentType listens"
                     + (language.map { " in \(Languages.name($0))" } ?? "")
                     + " and runs this prompt, in any app.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(PromptPreset(id: id, name: name.trimmingCharacters(in: .whitespaces),
                                        instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                                        engine: engine, model: model.trimmingCharacters(in: .whitespaces).isEmpty ? nil : model,
                                        language: language, shortcut: shortcut))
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
        .onAppear {
            refreshKey()
            if let e = engine, !model.isEmpty, !CloudModels.list(for: e).contains(model) { otherModel = true }
        }
    }

    private func refreshKey() {
        switch engine {
        case .openAI: hasKey = Keychain.get(Keychain.openAI) != nil
        case .anthropic: hasKey = Keychain.get(Keychain.anthropic) != nil
        default: hasKey = true
        }
    }
}


/// One choice on the Pill tab: the style drawn with sample values, its name and what it's for.
struct PillStyleCard: View {
    let style: PillStyle
    let selected: Bool
    let keyLabel: String
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 10) {
                // An overlay doesn't size its parent, so a wide pill can't stretch the card.
                RoundedRectangle(cornerRadius: 12).fill(Theme.backdrop)
                    .frame(maxWidth: .infinity).frame(height: 120)
                    .overlay(PillView(style: style, state: sample).scaleEffect(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 6) {
                    Text(style.label).font(.system(size: 13, weight: .semibold))
                    if style == .classic { Text("Default").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary) }
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Theme.violet : .secondary)
                }
                Text(style.explanation).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.violet : Color.primary.opacity(0.08),
                                                                     lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sample: PillState {
        PillState(phase: .listening, level: 0.55, label: [.compact, .dot, .cameraOnly].contains(style) ? nil : "Let's meet at four tomorrow",
                  mouth: PillSnapshots.sampleMouth(), watchingLips: true, faceVisible: true, silent: false, warned: false,
                  handsFree: false, keyLabel: keyLabel)
    }
}

private struct IdentifiedDictation: Identifiable {
    let d: SilentKit.Dictation
    var id: Date { d.date }
}

/// What you said next to what was typed, with the words cleanup changed highlighted.
struct DictationCompare: View {
    let d: SilentKit.Dictation
    let close: () -> Void
    let delete: () -> Void

    private var heard: String { d.raw.first ?? d.text }
    private var parts: [WordDiff.Part] { WordDiff.compare(heard, d.text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Compare").font(.system(size: 18, weight: .bold))
                Text(d.date.formatted(.dateTime.weekday().month(.abbreviated).day().hour().minute()))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }

            HStack(spacing: 8) {
                chip(d.mode.capitalized, "waveform")
                if let app = d.app { chip(app, "app") }
                chip(engineLabel, d.fellBack == true ? "exclamationmark.triangle" : "sparkles")
                if let s = d.speechSeconds { chip("Words in \(seconds(s))", "timer") }
                if let s = d.cleanupSeconds, d.fellBack != true { chip("Cleanup \(seconds(s))", "timer") }
            }

            if d.fellBack == true || d.cleanupProblem != nil {
                Label(d.fellBack == true ? "Cleanup didn't run, so your words were typed as heard. \(d.cleanupProblem ?? "")"
                                         : "Cleaned by \(d.engine), with a note: \(d.cleanupProblem ?? "")",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Theme.amber)
            }

            HStack(alignment: .top, spacing: 14) {
                column(title: "What you said", subtitle: d.mode == "silent" ? "Read from your lips · removed words in pink" : "Heard from your voice · removed words in pink",
                       text: highlighted(showAdded: false, colour: Theme.pink), copy: heard)
                column(title: "What was typed", subtitle: changedSummary,
                       text: highlighted(showAdded: true, colour: Theme.green), copy: d.text)
            }

            if d.raw.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Other guesses").font(.system(size: 12, weight: .semibold))
                    ForEach(Array(d.raw.dropFirst().enumerated()), id: \.offset) { _, g in
                        Text(g).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }

            HStack {
                if let id = d.clipID, ClipStore.hasClip(id) {
                    Label(ClipStore.hasMotion(id) ? "Mouth clip and AirPods motion saved for learning" : "Mouth clip saved for learning",
                          systemImage: "mouth").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Delete", role: .destructive, action: delete)
            }
        }
        .padding(22)
        .frame(width: 720)
    }

    private var changedSummary: String {
        if d.fellBack == true || d.engine.isEmpty || d.engine == "None" { return "Typed as heard" }
        let changed = parts.contains { if case .same = $0 { return false }; return true }
        return changed ? "Changed by \(d.engine) · new words in green" : "\(d.engine) changed no words"
    }

    private var engineLabel: String {
        if d.fellBack == true { return "Typed without cleanup" }
        return d.engine.isEmpty ? "No cleanup" : d.engine
    }

    /// The left column shows heard words with removed ones marked; the right shows typed words with added ones marked.
    private func highlighted(showAdded: Bool, colour: Color) -> Text {
        var out = Text("")
        var first = true
        for p in parts {
            let words: String
            let marked: Bool
            switch p {
            case .same(let w): words = w; marked = false
            case .removed(let w): if showAdded { continue }; words = w; marked = true
            case .added(let w): if !showAdded { continue }; words = w; marked = true
            }
            let piece = marked ? Text(words).foregroundColor(colour).bold() : Text(words)
            out = first ? piece : out + Text(" ") + piece
            first = false
        }
        return out
    }

    private func column(title: String, subtitle: String, text: Text, copy: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copy, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless).help("Copy")
            }
            text.font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardStroke))
    }

    private func chip(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func seconds(_ s: Double) -> String { s < 1 ? "\(Int(s * 1000)) ms" : String(format: "%.1f s", s) }
}


/// The microphones in the order SilentType tries them: the first one that's connected is used.
/// Bluetooth headset mics start at the bottom because opening one makes music sound flat.
struct MicOrderList: View {
    @ObservedObject var engine: DictationEngine
    @State private var connected: [AudioDevices.Input] = []

    private var order: [String] { AudioDevices.order(priority: engine.settings.micPriority) }
    private var inUse: String? { AudioDevices.pick(priority: engine.settings.micPriority)?.uid }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Microphone order").font(Typo.rowTitle)
                Text("SilentType uses the first microphone on this list that's connected. Move one up to prefer it.")
                    .font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, Space.xs)
            ForEach(Array(order.enumerated()), id: \.element) { index, uid in
                row(index: index, uid: uid)
            }
            if engine.settings.micPriority.isEmpty == false {
                Button("Reset to the recommended order") { save([]) }
                    .buttonStyle(.link).font(Typo.help)
            }
        }
        .padding(.vertical, Space.m)
        .onAppear { connected = AudioDevices.inputs() }
    }

    private func row(index: Int, uid: String) -> some View {
        let mic = connected.first { $0.uid == uid }
        let kind = mic.map(AudioDevices.kind)
        let name = mic?.name ?? engine.settings.micNames[uid] ?? "Microphone"
        return HStack(spacing: Space.m) {
            Text("\(index + 1)").font(Typo.help.monospacedDigit()).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.s) {
                    Text(name).font(Typo.body).lineLimit(1)
                    if uid == inUse {
                        Text("In use").font(Typo.caption.weight(.semibold)).foregroundStyle(Theme.violet)
                            .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                            .background(Theme.violet.opacity(0.12), in: Capsule()).fixedSize()
                    }
                }
                Text(mic == nil ? "Not connected" : kind == .bluetooth
                     ? "Bluetooth headset · switches headphones to call quality while in use"
                     : (kind?.label ?? ""))
                    .font(Typo.help).foregroundStyle(kind == .bluetooth ? Theme.amber : .secondary).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            Button { move(uid, by: -1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(index == 0).help("Prefer this microphone")
            Button { move(uid, by: 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(index == order.count - 1).help("Use this one later")
        }
        .controlSize(.small)
        .padding(.vertical, Space.xs)
        .opacity(mic == nil ? 0.55 : 1)
    }

    private func move(_ uid: String, by step: Int) {
        var list = order
        guard let i = list.firstIndex(of: uid) else { return }
        let j = i + step
        guard list.indices.contains(j) else { return }
        list.swapAt(i, j)
        save(list)
    }

    private func save(_ list: [String]) {
        var names = engine.settings.micNames
        for m in connected { names[m.uid] = m.name }
        engine.update {
            $0.micPriority = list
            $0.micNames = names.filter { list.contains($0.key) }
            $0.micUID = nil
        }
    }
}


/// One way to show a lip score everywhere, so Home, the menu and the Lip learning page agree.
enum LipPercent {
    static func text(_ accuracy: Double) -> String {
        let pct = Int((accuracy * 100).rounded())
        return accuracy > 0 && pct == 0 ? "<1%" : "\(pct)%"
    }
}
