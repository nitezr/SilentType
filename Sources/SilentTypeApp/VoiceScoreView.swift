import AppKit
import SilentKit
import SwiftUI

/// Scores voice models on sentences you've read, the way a dictation hears you: with your
/// vocabulary and the wrong-language check, before AI cleanup.
enum VoiceScorer {
    /// One sentence and your recording of it. Recordings stay in memory and are gone when the test closes.
    struct Reading: Sendable {
        var sentence: String
        var samples: [Float]
    }

    static func heard(_ samples: [Float], by speech: SpeechEngine, language: String, vocabulary: Vocabulary) async -> String? {
        guard let text = try? await speech.hear(samples, language: language) else { return nil }
        return vocabulary.apply(to: Fillers.remove(text))
    }

    /// Plays the recordings to another model on this Mac. nil when the model can't be used here.
    static func score(_ readings: [Reading], model id: String, language: String, vocabulary: Vocabulary) async -> VoiceScore.Model? {
        if id == "apple-speech" {
            // Preparing Apple's speech would fetch its model if macOS doesn't have it yet.
            guard #available(macOS 26, *), await AppleSpeech.isInstalled(language) else { return nil }
        } else if Languages.voiceModel(id, covers: language) != true {
            return nil
        }
        let speech = SpeechEngine()
        await speech.setVocabulary(vocabulary.allTerms)
        await speech.prepare(model: id, language: language)
        // A model that can't load falls back to Apple's speech, which isn't what was asked for.
        guard await speech.state == .ready, await speech.activeModel == id else { return nil }
        var results: [(sentence: String, heard: String)] = []
        for r in readings {
            guard !Task.isCancelled, let text = await heard(r.samples, by: speech, language: language, vocabulary: vocabulary) else { return nil }
            results.append((r.sentence, text))
        }
        return VoiceScore.Model(id: id, readings: results)
    }
}

/// The voice test: shows one sentence at a time, records you reading it, then compares what each
/// voice model on this Mac heard with what was shown.
@MainActor
final class VoiceScoreSession: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case ready, reading, checking, done
        /// The last reading wasn't counted.
        case again(Problem)
        /// Playing the recordings to your other voice models.
        case comparing(String)
    }

    enum Problem: Equatable {
        case tooShort, silent, different, notListening
        case device(String)

        var message: String {
            switch self {
            case .tooShort: return "That was too quick. Press Space, read the sentence, then press Space again."
            case .silent: return "I didn't hear you. Check your microphone and read the sentence again."
            case .different: return "That sounded very different from the sentence. Read it again, or count it if you read it right."
            case .notListening: return "Your voice model isn't ready. Wait a moment, then read it again."
            case .device(let why): return why
            }
        }
    }

    @Published private(set) var phase: Phase
    @Published private(set) var index = 0
    @Published private(set) var score: VoiceScore?
    @Published private var counted: [Int: (reading: VoiceScorer.Reading, heard: String)] = [:]

    let sentences = VoiceScore.testSentences
    private let engine: DictationEngine
    private let installed: Set<String>
    private let audio = AudioRecorder()
    private let language: String
    private var open = false
    private var lastPress = Date.distantPast
    private var spaceKey: Any?
    private var held: (reading: VoiceScorer.Reading, heard: String)?
    private var lastCounted: Int?
    private var work: Task<Void, Never>?

    init(engine: DictationEngine, installed: Set<String>, showing phase: Phase = .ready, score: VoiceScore? = nil) {
        self.engine = engine
        self.installed = installed
        self.phase = phase
        self.score = score
        language = Self.language(engine.settings) ?? Languages.english
    }

    /// The test sentences are in English.
    static func language(_ settings: SilentKit.Settings) -> String? {
        settings.languages.first { Languages.code($0) == "en" }
    }

    var sentence: String { sentences.indices.contains(index) ? sentences[index] : "" }
    var busy: Bool {
        switch phase {
        case .reading, .checking, .comparing: return true
        default: return false
        }
    }
    var canUndo: Bool { lastCounted != nil && phase == .ready }
    var canScore: Bool { counted.count >= VoiceScore.minimum && !busy }

    // MARK: Opening and closing

    func start() {
        guard !open else { return }
        open = true
        engine.startPractice()
        // A plain Space isn't delivered to a SwiftUI keyboardShortcut in a sheet, so watch for it here.
        spaceKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, event.window?.sheetParent != nil,
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
            if !event.isARepeat { MainActor.assumeIsolated { self?.press() } }
            return nil
        }
        MediaControl.begin(engine.settings.mediaAction)
    }

    func stop() {
        guard open else { return }
        open = false
        work?.cancel()
        if let spaceKey { NSEvent.removeMonitor(spaceKey) }
        spaceKey = nil
        if phase == .reading { _ = audio.stop() }
        counted = [:]
        held = nil
        MediaControl.end()
        engine.shortcutsPaused = false
    }

    // MARK: Reading

    /// Space: start reading, then finish.
    func press() {
        // A double click is one step.
        guard open, Date().timeIntervalSince(lastPress) > 0.4 else { return }
        lastPress = Date()
        switch phase {
        case .ready, .again: begin()
        case .reading: finish()
        case .checking, .comparing, .done: break
        }
    }

    private func begin() {
        held = nil
        do {
            try audio.start(priority: engine.settings.micPriority)
            phase = .reading
        } catch {
            phase = .again(.device(error.localizedDescription))
        }
    }

    private func finish() {
        let reading = VoiceScorer.Reading(sentence: sentence, samples: audio.stop())
        // 0.12 s a word is faster than anyone reads.
        guard Double(reading.samples.count) / 16_000 >= Double(Learning.words(sentence).count) * 0.12 else {
            phase = .again(.tooShort)
            return
        }
        phase = .checking
        work = Task {
            let heard = await engine.hearForScore(reading.samples, language: language)
            guard open else { return }
            guard let heard else { phase = .again(.notListening); return }
            // Usually a misread or a wrong microphone, but it can be the model's fault, so you decide.
            if Learning.wordAccuracy(reference: reading.sentence, hypothesis: heard) < 0.5 {
                held = (reading, heard)
                phase = .again(heard.isEmpty ? .silent : .different)
                return
            }
            count(reading, heard)
        }
    }

    /// Counts a reading that sounded different, mistakes and all.
    func countAnyway() {
        guard let held else { return }
        count(held.reading, held.heard)
    }

    private func count(_ reading: VoiceScorer.Reading, _ heard: String) {
        held = nil
        counted[index] = (reading, heard)
        lastCounted = index
        advance()
    }

    func skip() {
        guard !busy else { return }
        held = nil
        lastCounted = nil
        advance()
    }

    /// For when you misread: forgets the last reading and shows its sentence again.
    func undo() {
        guard canUndo, let last = lastCounted else { return }
        counted[last] = nil
        lastCounted = nil
        index = last
    }

    private func advance() {
        index += 1
        phase = .ready
        if index == sentences.count { finishTest() }
    }

    // MARK: Scoring

    /// Works out the score from what's been read so far.
    func finishTest() {
        guard counted.count >= VoiceScore.minimum else { phase = .done; return }
        let readings = counted.sorted { $0.key < $1.key }.map { $0.value }
        phase = .comparing("")
        work = Task {
            let current = await engine.voiceModel(for: language) ?? engine.settings.voiceModel
            var models = [VoiceScore.Model(id: current, readings: readings.map { ($0.reading.sentence, $0.heard) })]
            let vocabulary = Vocabulary.load()
            keep(models, sentences: readings.count)
            for m in ModelCatalog.voice where m.available && m.id != current && installed.contains(m.id) {
                guard !Task.isCancelled else { return }
                phase = .comparing(m.name)
                if let s = await VoiceScorer.score(readings.map { $0.reading }, model: m.id, language: language, vocabulary: vocabulary) {
                    models.append(s)
                    keep(models, sentences: readings.count)
                }
            }
            guard open, !Task.isCancelled else { return }
            phase = .done
        }
    }

    /// Saved after every model, so closing early keeps the scores so far.
    private func keep(_ models: [VoiceScore.Model], sentences: Int) {
        let result = VoiceScore(date: Date(), sentences: sentences, models: models)
        try? result.save()
        score = result
    }
}

struct VoiceScoreSheet: View {
    @ObservedObject var session: VoiceScoreSession
    /// Only for page snapshots: draws the sheet without starting the test.
    var preview = false
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .firstTextBaseline) {
                Text("Voice score").font(Typo.pageTitle)
                Spacer()
                if session.index < session.sentences.count, session.phase != .done {
                    Text("\(session.index + 1) of \(session.sentences.count)").font(Typo.body).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            switch session.phase {
            case .done: finished
            case .comparing(let name): comparing(name)
            default: reading
            }
        }
        .padding(Space.xl)
        .frame(width: 620, height: 400)
        .onAppear { if !preview { session.start() } }
        .onDisappear { session.stop() }
    }

    private var reading: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(session.sentence).font(Typo.reading)
                .foregroundStyle(session.phase == .checking ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack(spacing: Space.m) {
                if problem != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber) }
                Text(status).font(Typo.body).foregroundStyle(problem != nil ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                Button(action: session.press) { Text(primary) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(session.phase == .checking)
                if problem == .different || problem == .silent {
                    Button("Count it") { session.countAnyway() }.buttonStyle(QuietButtonStyle())
                }
                Spacer()
                if session.canUndo { Button("I misread that") { session.undo() }.buttonStyle(QuietButtonStyle()) }
                Button("Skip") { session.skip() }.buttonStyle(QuietButtonStyle()).disabled(session.busy)
                if session.canScore { Button("See score") { session.finishTest() }.buttonStyle(QuietButtonStyle()) }
                Button("Close", action: close).buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
    }

    private var problem: VoiceScoreSession.Problem? { if case .again(let p) = session.phase { return p } else { return nil } }

    private var primary: String {
        switch session.phase {
        case .reading: return "Done  (Space)"
        case .checking: return "Listening back\u{2026}"
        case .again: return "Read again  (Space)"
        default: return "Start reading  (Space)"
        }
    }

    private var status: String {
        switch session.phase {
        case .reading: return "Recording. Press Space when you finish."
        case .checking: return "Listening back\u{2026}"
        case .again(let why): return why.message
        default: return "Press Space, read the sentence aloud the way you normally dictate, then press Space again."
        }
    }

    private func comparing(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.m) {
                ProgressView().controlSize(.small)
                Text(name.isEmpty ? "Working out your score\u{2026}" : "Trying the same recordings on \(name)\u{2026}").font(Typo.body)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack {
                Spacer()
                Button("Close", action: close).buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            ScrollView {
                if let score = session.score {
                    VoiceScoreResults(score: score)
                } else {
                    Text("Read at least \(VoiceScore.minimum) sentences to get a score.").font(Typo.body).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Done", action: close).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Every model's score, and what the best one got wrong.
private struct VoiceScoreResults: View {
    let score: VoiceScore

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(score.models) { m in
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text(m.percent).font(Typo.rowTitle).monospacedDigit().frame(width: 40, alignment: .leading)
                        Text(VoiceScoreCard.name(m.id)).font(Typo.body)
                        Spacer()
                        Text("\(m.wrong) of \(m.words) words wrong").font(Typo.help).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            if score.models.count > 1 {
                Text("A difference of a few words can be chance.").font(Typo.help).foregroundStyle(.secondary)
            }
            if let best = score.models.first, !best.misses.isEmpty {
                Text("What \(VoiceScoreCard.name(best.id)) got wrong").font(Typo.sectionTitle)
                ForEach(Array(best.misses.enumerated()), id: \.offset) { _, miss in
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(miss.sentence).font(Typo.body)
                        Text(miss.heard.isEmpty ? "Heard nothing" : "Heard: \(miss.heard)").font(Typo.help).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The voice score on the Models page: what it is, the last result, and Start.
struct VoiceScoreCard: View {
    @ObservedObject var engine: DictationEngine
    /// Voice models already on this Mac.
    let installed: Set<String>
    @State private var session: VoiceScoreSession?
    @State private var score: VoiceScore?
    @State private var allowed = false

    private var english: Bool { VoiceScoreSession.language(engine.settings) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionTitle(title: "Your voice score", detail: "How many words each model gets right when you speak.")
            Card(rows: true) {
                if let score {
                    ForEach(score.models) { m in
                        OptionRow(title: Self.name(m.id), help: "\(m.wrong) of \(m.words) words wrong") {
                            HStack(spacing: Space.m) {
                                if engine.settings.voiceModel == m.id {
                                    Text("In use").font(Typo.help).foregroundStyle(.secondary)
                                } else if installed.contains(m.id) {
                                    Button("Use") { engine.update { $0.voiceModel = m.id } }.buttonStyle(QuietButtonStyle())
                                }
                                Text(m.percent).font(Typo.rowTitle).monospacedDigit().frame(width: 40, alignment: .trailing)
                            }
                        }
                        Divider()
                    }
                }
                OptionRow(title: score == nil ? "Read \(VoiceScore.testSentences.count) sentences aloud" : "Test again", help: help) {
                    if allowed {
                        Button(score == nil ? "Start" : "Test again") { session = VoiceScoreSession(engine: engine, installed: installed) }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(!engine.isIdle || !engine.speechReady || !english)
                    } else {
                        Button("Allow microphone") { Task { await Permission.microphone.request(); refresh() } }
                            .buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .sheet(item: $session, onDismiss: refresh) { session in
            VoiceScoreSheet(session: session, close: { self.session = nil })
        }
    }

    private var help: String {
        if !english { return "The test sentences are in English. Add English in Settings to take the test." }
        guard let score else {
            return "Every voice model on this Mac is scored on the same recordings, before AI cleanup. The recordings aren't kept."
        }
        return "Last tested \(score.date.formatted(date: .abbreviated, time: .omitted)) on \(score.sentences) sentences, before AI cleanup. A difference of a few words can be chance."
    }

    private func refresh() {
        allowed = Permission.microphone.isGranted
        score = VoiceScore.load()
    }

    static func name(_ id: String) -> String { ModelCatalog.voice.first { $0.id == id }?.name ?? id }
}
