import AppKit
import LipReader
import SilentKit
import SwiftUI

/// Reading practice: shows one sentence at a time, records your mouth while you read it, and saves
/// the clip labelled with the exact sentence. Read aloud, the mic is only used to check that you
/// read what was shown; audio is never kept. Read silently, the mic stays off.
@MainActor
final class PracticeSession: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case ready, reading, checking, done
        /// The last reading wasn't saved.
        case again(Problem)
    }

    enum Problem: Equatable {
        case noMouth, tooLong, tooShort, silent, still, different, notSaved
        case device(String)

        var message: String {
            switch self {
            case .noMouth: return "I couldn't see your mouth well enough. Face the camera in good light and read it again."
            case .tooLong: return "That took over 20 seconds. Press Space just before you start and right after you finish."
            case .tooShort: return "That was too quick. Press Space, read the sentence, then press Space again."
            case .silent: return "I didn't hear you. Read the sentence aloud."
            case .still: return "I didn't see your lips move. Shape every word as if you were speaking, without making a sound."
            case .different: return "That sounded different from the sentence. Read it again, or keep it if you read it right."
            case .notSaved: return "That reading couldn't be saved. Check that your Mac has free space, then read it again."
            case .device(let why): return why
            }
        }
    }

    @Published private(set) var phase: Phase = .ready
    @Published private(set) var index = 0
    @Published private(set) var saved = 0
    @Published private(set) var seconds = 0.0
    @Published private(set) var mouth: CGImage?
    @Published private(set) var faceVisible = false
    @Published private(set) var cutOff: MouthCrop.CutOff?

    /// True when you mouth the sentences without a sound.
    private(set) var silently: Bool
    let lines: [PracticeLine]
    private let engine: DictationEngine
    private let camera = Camera()
    private let audio = AudioRecorder()
    private let language: String
    private var clip = ClipBuilder()
    private var framesSeen = 0
    private var open = false
    private var lastPress = Date.distantPast
    private var spaceKey: Any?
    /// A reading that sounded different, kept in memory until you choose.
    private var held: Reading?
    private var lastClip: LipClip?

    private struct Reading {
        var pixels: [UInt8]
        var face: [UInt8]?
        var count: Int
    }

    init(engine: DictationEngine, lines: [PracticeLine], showing phase: Phase = .ready, mouth: CGImage? = nil, silently: Bool = false) {
        self.silently = silently
        self.engine = engine
        self.lines = lines
        self.phase = phase
        self.mouth = mouth
        faceVisible = mouth != nil
        language = engine.settings.languages.first(where: Languages.lipsRead) ?? Languages.english
    }

    /// What practice is made from: your dictations, vocabulary and what you've already read.
    private struct Material {
        var dictations: [String]
        var terms: [String]
        var practised: [String]

        init() {
            let clips = ClipStore.all()
            let english = { (language: String?) in Languages.lipsRead(language ?? Languages.english) }
            let history = History.recent(limit: 1000)
            // History has the tidied wording. A clip's own label is only needed once its dictation has expired.
            let inHistory = Set(history.compactMap(\.clipID))
            dictations = history.filter { english($0.language) }.map(\.text)
                + clips.filter { $0.practice != true && $0.readable && !inHistory.contains($0.id) }.map(\.label)
            terms = Vocabulary.load().allTerms
            practised = clips.filter { $0.practice == true }.map(\.label)
        }
    }

    /// New passages written on this Mac, as far as a model here can write them.
    static func write(engine: DictationEngine, count: Int, progress: @escaping @MainActor (Int) -> Void) async -> [PracticeLine] {
        guard let writer = await PracticeWriter.available(settings: engine.settings) else { return [] }
        let m = Material()
        return await writer.lines(count: count, dictations: m.dictations, terms: m.terms, practised: m.practised,
                                  progress: { await progress($0) })
    }

    /// A set of `count` sentences: what was written first, then dictated and everyday ones.
    static func make(engine: DictationEngine, count: Int, written: [PracticeLine] = []) -> PracticeSession {
        let m = Material()
        let lines = PracticeBuilder.lines(count: count, written: written, dictations: m.dictations, terms: m.terms, practised: m.practised)
        return PracticeSession(engine: engine, lines: lines)
    }

    var line: PracticeLine? { lines.indices.contains(index) ? lines[index] : nil }
    var canUndo: Bool { lastClip != nil && (phase == .ready || phase == .done) }

    // MARK: Opening and closing

    /// The camera stays on while practice is open, so each sentence starts without a wait.
    func start(silently: Bool) {
        guard !open else { return }
        open = true
        self.silently = silently
        engine.startPractice()
        // A plain Space isn't delivered to a SwiftUI keyboardShortcut in a sheet, so watch for it here.
        spaceKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, event.window?.sheetParent != nil,
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
            if !event.isARepeat { MainActor.assumeIsolated { self?.press() } }
            return nil
        }
        MediaControl.begin(silently ? .keep : engine.settings.mediaAction)
        camera.onCrop = { [weak self] crop in Task { @MainActor in self?.receive(crop) } }
        do { try camera.start(deviceID: engine.settings.cameraID, face: engine.readsFace) } catch { phase = .again(.device(error.localizedDescription)) }
    }

    func stop() {
        guard open else { return }
        open = false
        if let spaceKey { NSEvent.removeMonitor(spaceKey) }
        spaceKey = nil
        if phase == .reading && !silently { _ = audio.stop() }
        camera.stop()
        MediaControl.end()
        engine.shortcutsPaused = false
        engine.refreshLearning()
        // Show what the new readings say about silent mode straight away.
        if silently && saved > 0 { engine.checkLipReadiness() }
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
        case .checking, .done: break
        }
    }

    private func begin() {
        held = nil
        if !silently {
            do { try audio.start(priority: engine.settings.micPriority) } catch {
                phase = .again(.device(error.localizedDescription))
                return
            }
        }
        clip.reset()
        framesSeen = 0
        phase = .reading
    }

    private func finish() {
        guard let line else { return }
        let samples = silently ? [] : audio.stop()
        let faceShare = Double(clip.crops.count) / Double(max(1, framesSeen))
        guard faceShare > 0.6, let frames = clip.resampledFrames() else { phase = .again(.noMouth); return }
        guard frames.count >= ClipStore.frameRange.lowerBound else { phase = .again(.tooShort); return }
        guard frames.count <= ClipStore.frameRange.upperBound else { phase = .again(.tooLong); return }
        let reading = Reading(pixels: frames.pixels, face: frames.face, count: frames.count)
        if silently {
            // Nothing to listen to, so check that you mouthed something, and for long enough to be
            // the whole sentence (0.12 s a word is faster than anyone reads).
            guard clip.mouthMoved else { phase = .again(.still); return }
            guard frames.count >= line.text.split(separator: " ").count * 3 else { phase = .again(.tooShort); return }
            save(reading)
            return
        }
        phase = .checking
        Task {
            let heard = await engine.hear(samples, language: language)
            guard open else { return }
            // With no voice model ready there's nothing to check against, so trust the reader.
            if let heard {
                if heard.isEmpty { phase = .again(.silent); return }
                // Names are often misheard, so only a clearly different sentence is questioned.
                if Learning.wordAccuracy(reference: line.text, hypothesis: heard) < 0.5 {
                    held = reading
                    phase = .again(.different)
                    return
                }
            }
            save(reading)
        }
    }

    func keepAnyway() {
        guard let held else { return }
        save(held)
    }

    private func save(_ reading: Reading) {
        guard let line else { return }
        held = nil
        guard let stored = ClipStore.save(frames: reading.pixels, frameCount: reading.count, label: line.text,
                                          silent: silently, language: language, practice: true, face: reading.face) else {
            phase = .again(.notSaved)
            return
        }
        lastClip = stored
        saved += 1
        seconds += Double(stored.frameCount) / MouthClip.framesPerSecond
        advance()
    }

    func skip() {
        guard phase != .reading, phase != .checking else { return }
        held = nil
        lastClip = nil
        advance()
    }

    private func advance() {
        index += 1
        phase = index < lines.count ? .ready : .done
        if phase == .done { camera.stop(); mouth = nil }
    }

    /// Throws away the last saved reading and shows its sentence again.
    func undo() {
        guard canUndo, let last = lastClip else { return }
        ClipStore.delete(last.id)
        lastClip = nil
        saved -= 1
        seconds -= Double(last.frameCount) / MouthClip.framesPerSecond
        index -= 1
        if phase == .done { try? camera.start(deviceID: engine.settings.cameraID, face: engine.readsFace) }
        phase = .ready
    }

    private func receive(_ crop: MouthCrop?) {
        guard open, phase != .done else { return }
        faceVisible = crop != nil
        if cutOff != crop?.cutOff { cutOff = crop?.cutOff }
        if phase == .reading {
            framesSeen += 1
            if let crop { clip.add(crop) }
        }
        if let crop { mouth = DictationEngine.image(crop) }
    }
}

struct PracticeSheet: View {
    @ObservedObject var session: PracticeSession
    var silently = false
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .firstTextBaseline) {
                Text(silently ? "Silent practice" : "Reading practice").font(Typo.pageTitle)
                Spacer()
                if session.phase != .done {
                    Text("\(session.index + 1) of \(session.lines.count)").font(Typo.body).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(Theme.violet)
                        .frame(width: geo.size.width * Double(session.index) / Double(max(1, session.lines.count)))
                }
            }
            .frame(height: 4)

            if session.phase == .done { finished } else { reading }
        }
        .padding(Space.xl)
        .frame(width: 620, height: 400)
        .onAppear { session.start(silently: silently) }
        .onDisappear { session.stop() }
    }

    private var reading: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(session.line?.text ?? "").font(Typo.reading)
                .foregroundStyle(session.phase == .checking ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            HStack(spacing: Space.m) {
                mouth
                if problem { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber) }
                Text(status).font(Typo.body).foregroundStyle(problem ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            HStack(spacing: Space.s) {
                Button(action: session.press) { Text(primary) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(session.phase == .checking)
                if session.phase == .again(.different) {
                    Button("Keep it") { session.keepAnyway() }.buttonStyle(QuietButtonStyle())
                }
                Spacer()
                if session.canUndo { Button("Redo last") { session.undo() }.buttonStyle(QuietButtonStyle()) }
                Button("Skip") { session.skip() }.buttonStyle(QuietButtonStyle())
                    .disabled(session.phase == .reading || session.phase == .checking)
                Button("Finish", action: close).buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
    }

    private var mouth: some View {
        ZStack {
            Circle().fill(Color.primary.opacity(0.08))
            if let image = session.mouth, session.faceVisible {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: 56, height: 56).clipShape(Circle())
            } else {
                Image(systemName: "mouth").foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 56)
        .overlay(Circle().strokeBorder(session.phase == .reading ? Theme.pink : .clear, lineWidth: 3))
    }

    private var problem: Bool {
        if session.cutOff != nil, session.phase == .ready || session.phase == .reading { return true }
        if case .again = session.phase { return true } else { return false }
    }

    private var primary: String {
        switch session.phase {
        case .reading: return "Done  (Space)"
        case .checking: return "Checking\u{2026}"
        case .again: return "Read again  (Space)"
        default: return "Start reading  (Space)"
        }
    }

    private var status: String {
        if let cut = session.cutOff, session.phase == .ready || session.phase == .reading { return cut.advice }
        switch session.phase {
        case .reading: return session.faceVisible ? (silently ? "Watching your lips. Press Space when you finish." : "Reading. Press Space when you finish.") : "I can't see your mouth. Face the camera."
        case .checking: return "Checking\u{2026}"
        case .again(let why): return why.message
        default: return silently
            ? "Press Space, mouth the sentence without making a sound, then press Space again."
            : "Press Space, read the sentence aloud the way you normally talk, then press Space again."
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(session.saved == 0 ? "Nothing saved this time" : "\(session.saved) sentences saved").font(Typo.reading)
                if session.saved > 0 {
                    Text("That's \(PracticeCard.length(session.seconds)) of clear examples of your lips. \(silently ? "Some are set aside to score how well you're read in silence. The rest count" : "They count") the next time your lip model is tuned.")
                        .font(Typo.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack {
                Spacer()
                if session.canUndo { Button("Redo last") { session.undo() }.buttonStyle(QuietButtonStyle()) }
                Button("Done", action: close).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Reading practice on the Lip learning page: what it is, how much you've done, and Start.
struct PracticeCard: View {
    @ObservedObject var engine: DictationEngine
    @State private var session: PracticeSession?
    @State private var count = 20
    /// Sentences written so far while a set is being prepared.
    @State private var written: Int?
    @State private var writing: Task<Void, Never>?
    @State private var done = (sentences: 0, seconds: 0.0)
    @State private var allowed = false
    @AppStorage("practiceSilently") private var silently = false
    /// Mouthing needs only the camera.
    private var needed: [Permission] { silently ? [.camera] : [.camera, .microphone] }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Reading practice").font(.headline)
                Text("Read short messages, one sentence at a time, and SilentType saves how your lips move. They're written on this Mac, about the things you usually dictate. SilentType knows exactly what you said, so each one is a cleaner lesson than a normal dictation.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    PageTabs(items: [("Aloud", false), ("Silently", true)], selection: $silently)
                        .disabled(written != nil)
                    Text(silently ? "Mouth the words with no sound. People move their lips differently in silence, so this is the best lesson for Silent mode."
                                  : "Read the way you normally talk.")
                        .font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if done.sentences > 0 {
                    Text("\(done.sentences) sentences read so far, \(Self.length(done.seconds)) in total.")
                        .font(Typo.help).foregroundStyle(.secondary)
                }
                HStack(spacing: Space.s) {
                    if allowed {
                        Button(written.map { "Writing \($0) of \(count)\u{2026}" } ?? "Start practice", action: begin)
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!engine.isIdle || written != nil)
                        PageTabs(items: [("20 sentences", 20), ("40", 40), ("60", 60)], selection: $count)
                            .disabled(written != nil)
                    } else {
                        Button(silently ? "Allow camera" : "Allow camera and microphone") {
                            Task {
                                for p in needed where !p.isGranted { await p.request() }
                                refresh()
                            }
                        }
                        .buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: silently) { refresh() }
        .onDisappear { writing?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        // `item:`, not `isPresented:`, which can open with no session yet: an invisible, empty sheet
        // that blocks every click in the window.
        .sheet(item: $session, onDismiss: refresh) { session in
            PracticeSheet(session: session, silently: silently, close: { self.session = nil })
        }
    }

    /// Writes a new set, then opens it.
    private func begin() {
        guard writing == nil else { return }
        written = 0
        writing = Task {
            defer { written = nil; writing = nil }
            let lines = await PracticeSession.write(engine: engine, count: count) { written = $0 }
            // A dictation started in the meantime finishes first.
            while !engine.isIdle, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            session = .make(engine: engine, count: count, written: lines)
        }
    }

    private func refresh() {
        allowed = needed.allSatisfy(\.isGranted)
        let clips = ClipStore.all().filter { $0.practice == true }
        done = (clips.count, clips.reduce(0) { $0 + Double($1.frameCount) } / MouthClip.framesPerSecond)
    }

    static func length(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s) seconds" : "\(s / 60) min \(s % 60) s"
    }
}
