import AppKit
import CoreGraphics
import LipReader
import SilentKit

/// The whole dictation flow.
/// Voice: hold the key → record your voice (and your lips) → Parakeet → tidy → type → keep the
/// mouth clip, labelled with what you said, so SilentType learns your lips.
/// Silent: hold the key → watch your lips → lip reader → tidy → type.
/// Everything runs on this Mac.
@MainActor
final class DictationEngine: ObservableObject {
    enum Phase: Equatable {
        case idle
        case listening
        case transcribing
        case polishing
        case typed(String)
        case problem(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var mouth: CGImage?
    @Published private(set) var faceVisible = false
    @Published private(set) var speechState: SpeechEngine.State = .notLoaded
    @Published private(set) var lipModelReady = false
    /// 0...1 while the lip model downloads; nil otherwise.
    @Published private(set) var lipDownload: Double?
    @Published private(set) var lipDownloadError: String?
    /// 0...1 while built-in S1-mini downloads; nil otherwise.
    @Published private(set) var s1Download: Double?
    @Published private(set) var s1DownloadError: String?
    @Published private(set) var s1Downloaded = S1Mini.isDownloaded
    @Published private(set) var lastEngine: String?
    /// Shown in the pill after typing when cleanup failed or fell back.
    @Published private(set) var cleanupNote: String?
    @Published private(set) var last: SilentKit.Dictation?
    /// macOS refused the last paste (missing System & App Protection Override grant).
    @Published private(set) var pasteBlocked = false
    @Published private(set) var clipCount = ClipStore.count
    @Published var settings = SilentKit.Settings.load()
    @Published private(set) var learning = Learning.load()
    @Published private(set) var checkingLips = false
    /// Your words so far, shown in the pill while you talk.
    @Published private(set) var draft = ""
    @Published private(set) var stats = UsageStats.load()
    private var draftTask: Task<Void, Never>?
    private var framesSeen = 0

    let camera = Camera()
    private let audio = AudioRecorder()
    let headMotion = HeadMotion()
    private let speech = SpeechEngine()
    private let hotkey = Hotkey()
    private let corrections = CorrectionWatcher()
    private var reader: LipReader?
    private var clip = ClipBuilder()
    private var recording = false
    /// True after a quick tap: keep listening until the key is tapped again.
    @Published private(set) var handsFree = false
    /// This dictation was started with the no-cleanup shortcut.
    private var rawSession = false
    static let tapThreshold: TimeInterval = 0.4
    private var startedAt = Date()
    private var snapshot: ScreenSnapshot?
    private var cameraOn = false
    private var resetWork: DispatchWorkItem?
    private var levelTimer: Timer?

    init() {
        camera.onCrop = { [weak self] crop in Task { @MainActor in self?.receive(crop) } }
        hotkey.onPress = { [weak self] in self?.keyDown() }
        hotkey.onRelease = { [weak self] held in self?.keyUp(heldFor: held) }
        corrections.onLearn = { [weak self] found in self?.learnCorrection(found) }
        hotkey.onCancel = { [weak self] in self?.heldCancel() }
        hotkey.onEscape = { [weak self] in self?.cancel() }
        hotkey.onRepaste = { [weak self] in self?.repaste() }
        hotkey.onRaw = { [weak self] in self?.rawToggle() }
        loadSpeech()
        loadLipModel()
    }

    var hotkeyRunning: Bool { hotkey.isRunning }

    /// Pauses all shortcuts while a new one is being recorded in Settings.
    var shortcutsPaused: Bool {
        get { hotkey.suspended }
        set { hotkey.suspended = newValue }
    }

    private func applyShortcuts() {
        hotkey.keyCode = settings.dictationKeyCode.map(Int64.init)
        hotkey.pasteLast = settings.pasteLastShortcut
        hotkey.raw = settings.rawShortcut
    }

    var speechReady: Bool { speechState == .ready }
    var currentVoiceModel: ModelInfo? { ModelCatalog.voice.first { $0.id == settings.voiceModel } }

    func activate() {
        LoginItem.apply(settings.launchAtLogin)
        applyShortcuts()
        if !hotkey.isRunning { hotkey.start() }
        objectWillChange.send()
    }

    func update(_ change: (inout SilentKit.Settings) -> Void) {
        let oldModel = settings.voiceModel
        let oldLogin = settings.launchAtLogin
        change(&settings)
        try? settings.save()
        if settings.launchAtLogin != oldLogin { LoginItem.apply(settings.launchAtLogin) }
        applyShortcuts()
        if settings.voiceModel != oldModel { loadSpeech() }
    }

    /// Re-reads settings written by the `silenttype` command or an AI agent.
    func reloadSettings() {
        let fresh = SilentKit.Settings.load()
        guard fresh != settings else { return }
        let oldModel = settings.voiceModel
        settings = fresh
        applyShortcuts()
        if fresh.voiceModel != oldModel { loadSpeech() }
    }

    // MARK: Models

    func loadSpeech() {
        let id = settings.voiceModel
        speechState = .downloading
        Task {
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    self.speechState = await self.speech.state
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            await speech.prepare(model: id)
            watcher.cancel()
            speechState = await speech.state
            await speech.setVocabulary(Vocabulary.load().allTerms)
        }
    }

    static func lipModelFolder() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["SILENTTYPE_MODELS"] { candidates.append(URL(fileURLWithPath: env)) }
        candidates.append(Store.modelsFolder)
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("vocab.txt").path) }
    }

    /// Starts the lip model download. Only ever called from a button the user pressed.
    func downloadLipModel() {
        guard lipDownload == nil else { return }
        lipDownloadError = nil
        lipDownload = 0
        Task {
            do {
                try await LipModelPackage.install { p in
                    Task { @MainActor in if self.lipDownload != nil { self.lipDownload = max(self.lipDownload ?? 0, p) } }
                }
                lipDownload = nil
                loadLipModel()
            } catch {
                lipDownload = nil
                lipDownloadError = error.localizedDescription
            }
        }
    }

    /// Downloads S1-mini into SilentType itself (no Ollama). Only from a button press.
    func downloadS1() {
        guard s1Download == nil else { return }
        s1DownloadError = nil
        s1Download = 0
        Task {
            do {
                try await ModelFetch.file(from: S1Mini.downloadURL, sha256: S1Mini.sha256, expectedBytes: S1Mini.bytes, to: S1Mini.file) { p in
                    Task { @MainActor in if self.s1Download != nil { self.s1Download = max(self.s1Download ?? 0, p) } }
                }
                s1Download = nil
                s1Downloaded = true
                update { $0.cleanup = .s1Mini }
            } catch {
                s1Download = nil
                s1DownloadError = error.localizedDescription
            }
        }
    }

    func removeS1() {
        try? FileManager.default.removeItem(at: S1Mini.file)
        s1Downloaded = false
        if settings.cleanup == .s1Mini { update { $0.cleanup = .automatic } }
    }

    func removeLipModel() {
        LipModelPackage.remove()
        reader = nil
        lipModelReady = false
    }

    /// Checks made before 19 Dec 2026 ran the lip model on the GPU, where it returned noise, so
    /// their scores (1–8%) were wrong. Drop them once and measure again.
    private func redoBrokenChecks() {
        let fixed = Date(timeIntervalSince1970: 1_797_681_600) // 19 Dec 2026 12:00 UTC
        var state = Learning.load()
        guard state.history.contains(where: { $0.date < fixed }) else { return }
        state.history.removeAll { $0.date < fixed }
        Learning.save(state)
        learning = state
        checkLipReadiness()
    }

    /// A task's result if it finishes within `seconds`, else nil (the task keeps running).
    nonisolated static func value<T: Sendable>(of task: Task<T, Never>, within seconds: Double) async -> T? {
        await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
            let once = Once()
            Task { let v = await task.value; if once.claim() { done.resume(returning: v) } }
            Task { try? await Task.sleep(for: .seconds(seconds)); if once.claim() { done.resume(returning: nil) } }
        }
    }

    /// The lip encoder tuned to your face, if one has been trained (Models/Personal).
    nonisolated static func personalFolder() -> URL? {
        let dir = Store.modelsFolder.appendingPathComponent("Personal", isDirectory: true)
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("LipEncoder.mlmodelc").path) ? dir : nil
    }

    /// Records a newly installed personal model once, with the score it got on clips it never
    /// trained on (Personal/training.json, written by scripts/train_personal.py).
    private func notePersonalModel(installed: Bool) {
        var state = Learning.load()
        guard installed != state.adapterInstalled else { return }
        state.adapterInstalled = installed
        if installed, let dir = Self.personalFolder(),
           let data = try? Data(contentsOf: dir.appendingPathComponent("training.json")),
           let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let after = info["after"] as? Double {
            let clips = ((info["train"] as? Int) ?? 0) + ((info["test"] as? Int) ?? 0)
            state.lastTrainedClipCount = clips
            state.history.append(LipReadiness(date: Date(), clips: clips, wordAccuracy: after, adapter: true))
        }
        Learning.save(state)
        learning = state
    }

    private func loadLipModel() {
        guard let folder = Self.lipModelFolder() else { return }
        Task.detached(priority: .utility) {
            let personal = Self.personalFolder()
            guard let network = (try? CoreMLLipNetwork(folder: folder, personalEncoder: personal))
                ?? (try? CoreMLLipNetwork(folder: folder)) else { return }
            let reader = LipReader(network: network, tokens: network.tokens)
            await MainActor.run {
                self.reader = reader
                self.lipModelReady = true
                self.redoBrokenChecks()
                self.notePersonalModel(installed: personal != nil)
            }
        }
    }

    // MARK: Flow

    /// Settings › Shortcuts › Key works as: with Hold or tap (the default), hold the key while
    /// you talk and let go to finish, or tap it once to start hands-free and tap again to finish.
    /// Hold to talk always finishes on release; Tap always keeps listening until the next press.
    private func keyDown() {
        if recording && handsFree {
            handsFree = false
            finish()
            return
        }
        rawSession = false
        begin()
    }

    /// The dictate-without-cleanup shortcut: press once to start, again to finish.
    private func rawToggle() {
        if recording {
            if rawSession { handsFree = false; finish() }
            return
        }
        rawSession = true
        begin()
        if recording { handsFree = true } else { rawSession = false }
    }

    private func keyUp(heldFor held: TimeInterval) {
        guard recording, !handsFree else { return }
        switch settings.keyMode {
        case .hold: finish(); return
        case .tap: handsFree = true; return   // set on release, so ⇧A-style shortcuts still cancel
        case .both: break
        }
        if held < Self.tapThreshold {
            handsFree = true      // a quick tap: keep listening until the next tap
        } else {
            finish()
        }
    }

    private func heldCancel() {
        if recording && !handsFree { cancel() }
    }

    private func begin() {
        guard phase == .idle || isFinished else { return }
        corrections.stop()
        resetWork?.cancel()
        let mode = settings.inputMode
        if mode != .silent {
            guard Permission.microphone.isGranted else { show(.problem("SilentType needs the microphone. Open Settings to allow it.")); return }
            guard speechReady else { show(.problem(speechStatusText)); return }
        } else {
            guard lipModelReady else { show(.problem("The lip model isn't installed yet.")); return }
        }
        snapshot = ScreenContext.capture(settings: settings)

        let wantsCamera = mode != .voice || settings.learnLips
        cameraOn = false
        if wantsCamera && Permission.camera.isGranted {
            do { try camera.start(deviceID: settings.cameraID); cameraOn = true } catch {
                if mode == .silent { show(.problem(error.localizedDescription)); return }
            }
        } else if mode == .silent {
            show(.problem("Silent mode needs the camera. Open Settings to allow it."))
            return
        }
        if mode != .silent {
            do { try audio.start(priority: settings.micPriority) } catch {
                if cameraOn { camera.stop() }
                show(.problem(error.localizedDescription))
                return
            }
        }
        if settings.airpodsMotion && cameraOn && HeadMotion.authorized { headMotion.start() }
        clip.reset()
        framesSeen = 0
        mouth = nil
        faceVisible = false
        draft = ""
        recording = true
        startedAt = Date()
        phase = .listening
        MediaControl.begin(mode == .silent ? .keep : settings.mediaAction)
        if settings.playSounds { Chime.start() }
        if settings.liveDraft && mode != .silent { startDraft() }
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.level = self?.audio.level ?? 0 }
        }
    }

    /// Re-reads what you've said about once a second while you talk. Parakeet is fast enough
    /// that this costs little, and the final text is still made from the whole recording.
    private func startDraft() {
        draftTask?.cancel()
        let audio = self.audio, speech = self.speech
        draftTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                let samples = audio.snapshot()
                guard samples.count > 8_000, let text = try? await speech.transcribe(samples), !Task.isCancelled else { continue }
                await MainActor.run { if self?.recording == true { self?.draft = text } }
            }
        }
    }

    private func stopDraft() {
        draftTask?.cancel()
        draftTask = nil
        draft = ""
    }

    private func cancel() {
        handsFree = false
        rawSession = false
        guard recording else { return }
        recording = false
        MediaControl.end()
        stopDraft()
        levelTimer?.invalidate()
        if cameraOn { camera.stop() }
        _ = headMotion.stop()
        if settings.inputMode != .silent { _ = audio.stop() }
        phase = .idle
    }

    private func finish() {
        handsFree = false
        let rawOnly = rawSession
        rawSession = false
        guard recording else { return }
        recording = false
        MediaControl.end()
        stopDraft()
        if settings.playSounds { Chime.stop() }
        let spoken = Date().timeIntervalSince(startedAt)
        levelTimer?.invalidate()
        level = 0
        if cameraOn { camera.stop() }
        let motion = headMotion.stop()
        let mode = settings.inputMode
        let samples = mode == .silent ? [] : audio.stop()
        guard Date().timeIntervalSince(startedAt) >= 0.35 else { phase = .idle; return }

        let crops = clip
        let lipClip = cameraOn && crops.crops.count >= 8 ? crops.build() : nil
        let stored = settings.learnLips && mode != .silent && cameraOn ? crops.resampledFrames() : nil
        // Share of camera frames where the mouth was found (the camera may run below 30 fps).
        let faceShare = Double(crops.crops.count) / Double(max(1, framesSeen))
        if mode == .silent && lipClip == nil {
            show(.problem("I couldn't see your mouth. Face the camera in good light."))
            return
        }
        phase = .transcribing
        let settings = self.settings
        let snapshot = self.snapshot
        let reader = self.reader
        let speech = self.speech

        Task {
            var raw: [String] = []
            var source = CleanupRequest.Source.speech
            let speechStart = Date()
            // Lip reading runs alongside speech recognition, not after it.
            let lipTask: Task<[String], Never>? = (reader != nil && lipClip != nil) ? Task.detached(priority: .userInitiated) {
                guard let reader, let lipClip else { return [] }
                return ((try? reader.read(lipClip)) ?? []).map(\.text).filter { !$0.isEmpty }
            } : nil
            if mode != .silent {
                let text = (try? await speech.transcribe(samples)) ?? ""
                if !text.isEmpty { raw.append(text) }
            }
            if let lipTask {
                if mode == .silent || raw.isEmpty {
                    // Lips are all we have (Silent mode, or mouthed words in Voice mode): wait for them.
                    source = .lips
                    raw.append(contentsOf: await lipTask.value)
                } else if mode == .hybrid {
                    // Speech already heard you: use the lips only if they're ready almost at once,
                    // so Whisper mode stays as quick as Voice mode.
                    raw.append(contentsOf: await Self.value(of: lipTask, within: 0.35) ?? [])
                } else {
                    lipTask.cancel()
                }
            }
            guard !raw.isEmpty else {
                show(.problem(mode == .silent ? "I couldn't make out any words. Try moving your lips a little more."
                              : reader == nil ? "I didn't hear anything. To dictate without sound, download the lip model in Models."
                                              : "I didn't hear anything, and couldn't read your lips. Face the camera in good light."))
                return
            }
            let speechSeconds = Date().timeIntervalSince(speechStart)
            phase = .polishing
            let cleanupStart = Date()
            let vocabulary = Vocabulary.load()
            let style: AppStyle = rawOnly ? .verbatim : OutputRules.style(for: snapshot?.bundleID, settings: settings)
            if settings.removeFillers && style != .verbatim { raw = raw.map(Fillers.remove).filter { !$0.isEmpty } }
            if raw.isEmpty { show(.problem("Nothing to type.")); return }
            let preset = style == .verbatim ? nil : settings.prompt(for: snapshot?.bundleID)
            let request = CleanupRequest(source: source, candidates: raw, words: vocabulary.allTerms, style: style, screen: snapshot,
                                         extra: preset?.instruction, keepFillers: !settings.removeFillers)
            let cleaned = await Cleanup.runDetailed(request, settings: preset?.applied(to: settings) ?? settings)
            let cleanupSeconds = Date().timeIntervalSince(cleanupStart)
            if let problem = cleaned.problem {
                cleanupNote = cleaned.fellBack ? "Typed without cleanup · \(problem)" : "Cleaned by \(cleaned.engine) · \(problem)"
            } else {
                cleanupNote = nil
            }
            let text = style == .verbatim ? cleaned.text : SpokenFormatting.apply(vocabulary.apply(to: cleaned.text, lips: source == .lips))
            lastEngine = cleaned.engine
            guard !text.isEmpty else { show(.problem("Nothing to type.")); return }
            let pasted = pasteResult(Typer.type(text))
            UsageStats.record(text: text, seconds: spoken)
            stats = UsageStats.load()

            // Learn: keep the mouth clip, labelled with what you said, if the face was tracked well.
            var clipID: String?
            if let stored, faceShare > 0.6, source == .speech {
                clipID = ClipStore.save(frames: stored.pixels, frameCount: stored.count,
                                        label: RulesCleanup.format(raw[0], style: .verbatim), silent: false)?.id
                if let clipID { ClipStore.saveMotion(motion, for: clipID) }
                clipCount = ClipStore.count
                if clipCount % 10 == 0 { checkLipReadiness() }
            }
            var record = SilentKit.Dictation(mode: mode.rawValue, raw: raw, text: text, engine: cleaned.engine,
                                             app: snapshot?.appName, clipID: clipID)
            record.cleanupProblem = cleaned.problem
            record.speechSeconds = speechSeconds
            record.cleanupSeconds = rawOnly ? nil : cleanupSeconds
            record.fellBack = cleaned.fellBack
            last = record
            if settings.saveHistory { History.append(record, days: settings.historyDays) }
            if pasted {
                show(.typed(text))
                if style != .verbatim { corrections.watch(pasted: text, settings: settings) }
            }
        }
    }

    /// Runs text through the same cleanup as a dictation, for the Try it boxes. Types nothing.
    func preview(_ input: String, style: AppStyle, preset: PromptPreset?) async -> (text: String, engine: String, seconds: Double, problem: String?) {
        let start = Date()
        let settings = self.settings
        var raw = [input.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
        if settings.removeFillers && style != .verbatim { raw = raw.map(Fillers.remove).filter { !$0.isEmpty } }
        guard !raw.isEmpty else { return ("", "None", 0, nil) }
        let vocabulary = Vocabulary.load()
        let request = CleanupRequest(source: .speech, candidates: raw, words: vocabulary.allTerms, style: style, screen: nil,
                                     extra: preset?.instruction, keepFillers: !settings.removeFillers)
        let cleaned = await Cleanup.runDetailed(request, settings: preset?.applied(to: settings) ?? settings)
        let text = style == .verbatim ? cleaned.text : SpokenFormatting.apply(vocabulary.apply(to: cleaned.text, lips: false))
        return (text, cleaned.engine, Date().timeIntervalSince(start), cleaned.problem)
    }

    /// Fix the last dictation: retype nothing, but remember the right text and learn from it.
    /// You respelled a word SilentType typed: remember the spelling, and fix the saved dictation
    /// and its lip clip label so lip learning learns the right word too.
    func learnCorrection(_ found: Corrections.Found) {
        var vocabulary = Vocabulary.load()
        if vocabulary.add(replacements: [.init(heard: found.from.lowercased(), write: found.to)]) > 0 { try? vocabulary.save() }
        guard var record = last else { return }
        record.text = found.corrected
        last = record
        History.correct(date: record.date, to: found.corrected)
        if let id = record.clipID { ClipStore.relabel(id, to: found.corrected) }
    }

    func correctLast(to text: String) {
        guard var record = last, !text.isEmpty else { return }
        record.text = text
        last = record
        History.correct(date: record.date, to: text)
        if let id = record.clipID { ClipStore.relabel(id, to: text) }
        var vocabulary = Vocabulary.load()
        if vocabulary.learn(from: record.raw.first ?? "", corrected: text) { try? vocabulary.save() }
    }

    /// Measures how well the lip model reads you on your most recent clips (lips only, no audio,
    /// no cleanup). This is the number shown before you decide to switch to silent.
    func checkLipReadiness() {
        guard let reader, !checkingLips else { return }
        // A tuned model is only scored on clips recorded after its training, so the number stays fair.
        let pool = learning.adapterInstalled ? Array(ClipStore.all().dropFirst(learning.lastTrainedClipCount)) : ClipStore.all()
        let clips = Array(pool.suffix(20))
        guard clips.count >= (learning.adapterInstalled ? 5 : 1) else { return }
        checkingLips = true
        let adapter = learning.adapterInstalled
        let total = ClipStore.count
        Task.detached(priority: .utility) {
            var scores: [Double] = []
            for clip in clips {
                guard let frames = ClipStore.frames(clip),
                      let input = ClipBuilder.clip(fromStored: frames, count: clip.frameCount),
                      let best = (try? reader.read(input))?.first?.text else { continue }
                scores.append(Learning.wordAccuracy(reference: clip.label, hypothesis: best))
            }
            let accuracy = scores.isEmpty ? 0 : scores.reduce(0, +) / Double(scores.count)
            await MainActor.run {
                var state = Learning.load()
                state.history.append(LipReadiness(date: Date(), clips: total, wordAccuracy: accuracy, adapter: adapter))
                Learning.save(state)
                self.learning = state
                self.checkingLips = false
            }
        }
    }

    func deleteLipData() {
        ClipStore.deleteAll()
        clipCount = 0
        learning = Learning.load()
    }

    func refreshLearning() {
        clipCount = ClipStore.count
        learning = Learning.load()
    }

    /// Transcribes a saved recording on this Mac. Returns the text, tidied with your settings.
    func transcribe(file url: URL) async throws -> String {
        guard speechReady else { throw SpeechError.notReady }
        let samples = try await Task.detached(priority: .userInitiated) { try AudioRecorder.load(url) }.value
        let raw = try await speech.transcribe(samples)
        guard !raw.isEmpty else { return "" }
        let vocabulary = Vocabulary.load()
        let text = settings.removeFillers ? Fillers.remove(raw) : raw
        return SpokenFormatting.apply(vocabulary.apply(to: text, lips: false))
    }

    func copyLast() {
        guard let text = last?.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func refreshStats() { stats = UsageStats.load() }

    private func repaste() {
        guard let text = last?.text, !recording else { return }
        _ = pasteResult(Typer.type(text))
    }

    /// Paste problems are explained in the pill; the text is always on the clipboard.
    @discardableResult
    private func pasteResult(_ outcome: Typer.Outcome) -> Bool {
        switch outcome {
        case .pasted:
            pasteBlocked = false
            return true
        case .needsAccessibility:
            show(.problem(Typer.accessibilityMessage))
            return false
        case .blockedByMacOS:
            pasteBlocked = true
            show(.problem(Typer.blockedMessage))
            return false
        }
    }

    var speechStatusText: String {
        switch speechState {
        case .notLoaded: return "Getting ready…"
        case .downloading: return "Downloading the voice model…"
        case .loading: return "Loading the speech model…"
        case .ready: return "Ready"
        case .failed(let why): return "Speech model problem: \(why)"
        }
    }

    private var isFinished: Bool {
        if case .typed = phase { return true }
        if case .problem = phase { return true }
        return false
    }

    private func show(_ phase: Phase) {
        self.phase = phase
        let work = DispatchWorkItem { [weak self] in self?.phase = .idle }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (phase == .idle ? 0 : 2.5), execute: work)
    }

    private func receive(_ crop: MouthCrop?) {
        guard recording else { return }
        framesSeen += 1
        faceVisible = crop != nil
        guard let crop else { return }
        clip.add(crop)
        mouth = Self.image(crop)
    }

    static func image(_ crop: MouthCrop) -> CGImage? {
        let side = MouthCrop.side
        guard let provider = CGDataProvider(data: Data(crop.pixels) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}


/// Lets exactly one of several racing callers through.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if taken { return false }; taken = true; return true }
}
