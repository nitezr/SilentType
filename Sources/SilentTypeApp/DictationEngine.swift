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
    /// Set while part of your mouth or chin is outside the camera's picture.
    @Published private(set) var cutOff: MouthCrop.CutOff?
    @Published private(set) var speechState: SpeechEngine.State = .notLoaded
    @Published private(set) var lipModelReady = false
    /// 0...1 while the lip model downloads; nil otherwise.
    @Published private(set) var lipDownload: Double?
    @Published private(set) var lipDownloadError: String?
    /// The second lip reader: on this Mac, reading now, and 0...1 while it downloads.
    @Published private(set) var secondReaderInstalled = LipModelPackage.second.installed
    @Published private(set) var secondReaderReady = false
    @Published private(set) var secondReaderDownload: Double?
    @Published private(set) var secondReaderProblem: String?
    private var loadingLips = 0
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
    /// Set while the lip model is being tuned to you.
    @Published private(set) var tuning: TuningProgress?
    @Published private(set) var tuningProblem: String?
    private var tuningTask: Task<Void, Never>?
    /// Your words so far, shown in the pill while you talk.
    @Published private(set) var draft = ""
    @Published private(set) var stats = UsageStats.load()
    private var draftTask: Task<Void, Never>?
    private var framesSeen = 0

    let camera = Camera()
    private let audio = AudioRecorder()
    private let speech = SpeechEngine()
    private let hotkey = Hotkey()
    private let corrections = CorrectionWatcher()
    private var reader: LipReader?
    private var clip = ClipBuilder()
    private var recording = false
    /// True after a quick tap: keep listening until the key is tapped again.
    @Published private(set) var handsFree = false
    /// The one button shown with a problem in the pill, if any.
    @Published private(set) var problemAction: PillAction?
    /// How the current dictation was started: the dictation key, or a shortcut that picks
    /// no cleanup, a prompt, or a language.
    private struct Session {
        var raw = false
        var prompt: PromptPreset?
        var language: String?
        /// Started by a press-to-start, press-to-finish shortcut rather than the dictation key.
        var shortcut = false
    }
    private var session = Session() { didSet { activePrompt = session.prompt } }
    /// The prompt whose own key started this dictation, for the pill.
    @Published private(set) var activePrompt: PromptPreset?
    /// The key that finishes the current dictation.
    var finishKeyLabel: String { activePrompt?.shortcut?.label ?? settings.dictationKeyLabel }
    /// The language the current (or last) dictation listens in.
    @Published private(set) var activeLanguage = Languages.english
    /// Which engine hears each of your languages, for Settings ("Parakeet Ultra", "Apple speech").
    @Published private(set) var languageRoutes: [String: SpeechEngine.Route] = [:]
    static let tapThreshold: TimeInterval = 0.4
    /// When the last dictation began, or when SilentType opened.
    private(set) var startedAt = Date()
    private var snapshot: ScreenSnapshot?
    private var cameraOn = false
    private var resetWork: DispatchWorkItem?
    private var levelTimer: Timer?

    init() {
        camera.onCrop = { [weak self] crop in Task { @MainActor in self?.receive(crop) } }
        hotkey.onPress = { [weak self] id in self?.keyDown(id) }
        hotkey.onRelease = { [weak self] held in self?.keyUp(heldFor: held) }
        corrections.onLearn = { [weak self] found in self?.learnCorrection(found) }
        hotkey.onCancel = { [weak self] in self?.heldCancel() }
        hotkey.onEscape = { [weak self] in self?.cancel() }
        hotkey.onRepaste = { [weak self] in self?.repaste() }
        hotkey.onRaw = { [weak self] in self?.shortcutToggle(Session(raw: true, shortcut: true)) }
        hotkey.onCombo = { [weak self] id in self?.combo(id) }
        loadSpeech()
        loadLipModel()
        prepareCamera()
    }

    /// Sets the camera up ahead of the next dictation. It stays off until you dictate.
    private func prepareCamera() {
        guard settings.learnLips || settings.inputMode != .voice, Permission.camera.isGranted else { return }
        camera.prepare(deviceID: settings.cameraID)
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
        var combos: [String: KeyCombo] = [:]
        if settings.secondLanguage != nil, let c = settings.secondLanguageShortcut { combos["language2"] = c }
        var holds: [Int64: String] = [:]
        for p in settings.prompts {
            guard let c = p.shortcut else { continue }
            if c.isSingleKey { holds[Int64(c.keyCode)] = "prompt:" + p.id } else { combos["prompt:" + p.id] = c }
        }
        hotkey.combos = combos
        hotkey.holds = holds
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
        let oldLanguages = settings.languages
        let oldLogin = settings.launchAtLogin
        let oldReaders = readsFace
        let oldCamera = settings.cameraID
        change(&settings)
        if settings.cameraID != oldCamera { prepareCamera() }
        try? settings.save()
        if readsFace != oldReaders { readersChanged() }
        if settings.launchAtLogin != oldLogin { LoginItem.apply(settings.launchAtLogin) }
        applyShortcuts()
        if settings.voiceModel != oldModel || settings.languages.first != oldLanguages.first { loadSpeech() }
        else if settings.languages != oldLanguages { refreshLanguages(warm: true) }
    }

    /// Re-reads settings written by the `silenttype` command or an AI agent.
    func reloadSettings() {
        let fresh = SilentKit.Settings.load()
        guard fresh != settings else { return }
        let oldModel = settings.voiceModel
        let oldLanguages = settings.languages
        let oldReaders = readsFace
        settings = fresh
        if readsFace != oldReaders { readersChanged() }
        applyShortcuts()
        if fresh.voiceModel != oldModel || fresh.languages.first != oldLanguages.first { loadSpeech() }
        else if fresh.languages != oldLanguages { refreshLanguages(warm: true) }
    }

    // MARK: Models

    func loadSpeech() {
        let id = settings.voiceModel
        let language = settings.primaryLanguage
        speechState = .downloading
        Task {
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    self.speechState = await self.speech.state
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            await speech.prepare(model: id, language: language)
            watcher.cancel()
            speechState = await speech.state
            await speech.setVocabulary(Vocabulary.load().allTerms)
            refreshLanguages(warm: true)
        }
    }

    /// Works out which engine hears each language you picked. With `warm`, also gets a language
    /// ready that Apple's speech will hear (macOS fetches its model once if it's missing).
    func refreshLanguages(warm: Bool = false) {
        let languages = settings.languages
        let speech = self.speech
        Task {
            var routes: [String: SpeechEngine.Route] = [:]
            for l in languages { routes[l] = await speech.route(for: l) }
            languageRoutes = routes
            if warm { for l in languages.dropFirst() { await speech.warm(language: l) } }
        }
    }

    /// Plain words for which engine hears a language.
    func routeLabel(_ language: String) -> String? {
        switch languageRoutes[language] {
        case .model(let id): return ModelCatalog.voice.first { $0.id == id }?.name ?? id
        case .apple: return "Apple speech (built into macOS)"
        case .unavailable: return nil
        case nil: return "Checking\u{2026}"
        }
    }

    nonisolated static func lipModelFolder() -> URL? {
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
                try await LipModelPackage.main.install { p in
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

    /// Whether clips should keep the whole face, for the second reader.
    var readsFace: Bool { settings.silentLab && settings.secondLipReader && secondReaderInstalled }

    /// Downloads the second lip reader and turns it on. Only from a button press.
    func downloadSecondReader() {
        guard secondReaderDownload == nil else { return }
        secondReaderProblem = nil
        secondReaderDownload = 0
        Task {
            do {
                try await LipModelPackage.second.install { p in
                    Task { @MainActor in if self.secondReaderDownload != nil { self.secondReaderDownload = max(self.secondReaderDownload ?? 0, p) } }
                }
                secondReaderDownload = nil
                update { $0.secondLipReader = true }
                secondReaderInstalled = true
                readersChanged()
            } catch {
                secondReaderDownload = nil
                secondReaderProblem = error.localizedDescription
            }
        }
    }

    func removeSecondReader() {
        update { $0.secondLipReader = false }
        LipModelPackage.second.remove()
        secondReaderInstalled = false
    }

    /// The score on show belongs to the readers that were in use, so measure again when they change.
    private func readersChanged() {
        var state = Learning.load()
        state.silentCheck = nil
        Learning.save(state)
        learning = state
        loadLipModel { $0.checkLipReadiness() }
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
        LipModelPackage.main.remove()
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

    /// The lip encoder tuned to your face, if one has been trained (Models/Personal).
    nonisolated static func personalFolder() -> URL? {
        let dir = Store.modelsFolder.appendingPathComponent("Personal", isDirectory: true)
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("LipEncoder.mlmodelc").path) ? dir : nil
    }

    /// Records a newly installed or replaced personal model once, with the score it got on clips it
    /// never trained on (Personal/training.json, written by LipTuner).
    private func notePersonalModel(installed: Bool) {
        var state = Learning.load()
        guard state.note(Self.personalFolder().flatMap(PersonalTraining.load), installed: installed) else { return }
        Learning.save(state)
        learning = state
    }

    private func loadLipModel(then done: @escaping @MainActor (DictationEngine) -> Void = { _ in }) {
        guard let folder = Self.lipModelFolder() else { return }
        loadingLips += 1
        let turn = loadingLips, both = readsFace
        Task.detached(priority: .utility) {
            let personal = Self.personalFolder()
            guard let network = (try? CoreMLLipNetwork(folder: folder, personalEncoder: personal))
                ?? (try? CoreMLLipNetwork(folder: folder)) else { return }
            let reader = LipReader(network: network, tokens: network.tokens)
            if both { reader.second = (try? FlareNetwork(folder: Store.modelsFolder)).flatMap { SecondReader($0, first: network.tokens) } }
            await MainActor.run {
                // A newer load, with other readers, has started since.
                guard turn == self.loadingLips else { return }
                self.reader = reader
                self.secondReaderReady = reader.second != nil
                if both && reader.second == nil { self.secondReaderProblem = "The second reader couldn't be opened. Remove it and download it again." }
                self.lipModelReady = true
                self.redoBrokenChecks()
                self.notePersonalModel(installed: personal != nil)
                done(self)
            }
        }
    }

    // MARK: Flow

    /// Settings › Shortcuts › Key works as: with Hold or tap (the default), hold the key while
    /// you talk and let go to finish, or tap it once to start hands-free and tap again to finish.
    /// Hold to talk always finishes on release; Tap always keeps listening until the next press.
    /// A prompt's own single key works the same way, with that prompt.
    private func keyDown(_ id: String?) {
        if recording && handsFree {
            handsFree = false
            finish()
            return
        }
        guard !recording else { return }
        session = Session(prompt: id.flatMap(prompt))
        begin()
        if !recording { session = Session() }
    }

    private func prompt(_ id: String) -> PromptPreset? { settings.prompts.first { "prompt:" + $0.id == id } }

    /// A press-to-start, press-to-finish shortcut (no cleanup, a prompt, or your second language).
    private func shortcutToggle(_ start: Session) {
        if recording {
            if session.shortcut { handsFree = false; finish() }
            return
        }
        session = start
        begin()
        if recording { handsFree = true } else { session = Session() }
    }

    private func combo(_ id: String) {
        if id == "language2", let second = settings.secondLanguage {
            shortcutToggle(Session(language: second, shortcut: true))
        } else if id.hasPrefix("prompt:"), let p = prompt(id) {
            shortcutToggle(Session(prompt: p, shortcut: true))
        } else if recording && session.shortcut {
            shortcutToggle(Session())
        }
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
        guard !shortcutsPaused, phase == .idle || isFinished else { return }
        corrections.stop()
        resetWork?.cancel()
        let mode = settings.inputMode
        if mode != .silent {
            guard Permission.microphone.isGranted else { show(.problem("SilentType needs the microphone to hear you."), action: .permission(.microphone)); return }
            guard speechReady else { show(.problem(speechStatusText)); return }
        } else {
            guard lipModelReady else { show(.problem("Silent mode needs the lip model. Download it in Models."), action: .openPage(.models)); return }
        }
        snapshot = ScreenContext.capture(settings: settings)
        activeLanguage = settings.language(for: snapshot?.bundleID, prompt: session.prompt, forced: session.language)
        if mode == .silent && !Languages.lipsRead(activeLanguage) {
            show(.problem("Silent mode reads English lips only for now. Switch to Voice to dictate in \(Languages.name(activeLanguage))."))
            return
        }

        let wantsCamera = mode != .voice || settings.learnLips
        cameraOn = false
        if wantsCamera && Permission.camera.isGranted {
            do { try camera.start(deviceID: settings.cameraID, face: readsFace); cameraOn = true } catch {
                if mode == .silent { show(.problem(error.localizedDescription)); return }
            }
        } else if mode == .silent {
            show(.problem("Silent mode needs the camera to see your lips."), action: .permission(.camera))
            return
        }
        if mode != .silent {
            do { try audio.start(priority: settings.micPriority) } catch {
                if cameraOn { camera.stop() }
                show(.problem(error.localizedDescription))
                return
            }
        }
        clip.reset()
        framesSeen = 0
        mouth = nil
        faceVisible = false
        cutOff = nil
        draft = ""
        recording = true
        startedAt = Date()
        phase = .listening
        MediaControl.begin(mode == .silent ? .keep : settings.mediaAction)
        // The camera takes a moment to start. In Silent mode the sound waits for it, so you don't
        // mouth your first words before it can see them.
        if settings.playSounds && mode != .silent { Chime.start() }
        if settings.liveDraft { mode == .silent ? startLipDraft() : startDraft() }
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.level = self?.audio.level ?? 0 }
        }
    }

    /// Re-reads what you've said about once a second while you talk. Parakeet is fast enough
    /// that this costs little, and the final text is still made from the whole recording.
    private func startDraft() {
        draftTask?.cancel()
        let audio = self.audio, speech = self.speech, language = activeLanguage
        draftTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                let samples = audio.snapshot()
                guard samples.count > 8_000, let text = try? await speech.transcribe(samples, language: language),
                      await speech.matches(text, language), !Task.isCancelled else { continue }
                await MainActor.run { if self?.recording == true { self?.draft = text } }
            }
        }
    }

    /// The same for Silent mode: reads your lips again about once a second while you mouth.
    private func startLipDraft() {
        draftTask?.cancel()
        guard let reader else { return }
        draftTask = Task.detached(priority: .userInitiated) { [weak self] in
            var draft = LipDraft()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, let crops = await self?.clip, let clip = crops.build(),
                      let text = try? draft.update(clip, reader: reader), !Task.isCancelled else { continue }
                await self?.showDraft(text)
            }
        }
    }

    private func showDraft(_ text: String) {
        // The task may have been stopped while this waited for the main thread.
        guard recording, !Task.isCancelled, !text.isEmpty else { return }
        draft = text
    }

    private func stopDraft() {
        draftTask?.cancel()
        draftTask = nil
        draft = ""
    }

    private func cancel() {
        handsFree = false
        session = Session()
        guard recording else { return }
        recording = false
        MediaControl.end()
        stopDraft()
        levelTimer?.invalidate()
        if cameraOn { camera.stop() }
        if settings.inputMode != .silent { _ = audio.stop() }
        phase = .idle
    }

    private func finish() {
        handsFree = false
        let current = session
        let rawOnly = current.raw
        let language = activeLanguage
        let lipsRead = Languages.lipsRead(language)
        session = Session()
        guard recording else { return }
        recording = false
        MediaControl.end()
        stopDraft()
        if settings.playSounds { Chime.stop() }
        let spoken = Date().timeIntervalSince(startedAt)
        levelTimer?.invalidate()
        level = 0
        if cameraOn { camera.stop() }
        let mode = settings.inputMode
        let samples = mode == .silent ? [] : audio.stop()
        // How much you'd said before the camera first saw your mouth.
        let unseen = max(0, (camera.firstMouth ?? 0) - (audio.firstSound ?? .infinity))
        guard Date().timeIntervalSince(startedAt) >= 0.35 else { phase = .idle; return }

        let crops = clip
        // The lip model reads English only, so other languages keep the clip for learning but don't read it.
        let lipClip = cameraOn && lipsRead && crops.crops.count >= 8 ? crops.build() : nil
        let learns = settings.learnLips && mode != .silent
        let stored = learns && cameraOn ? crops.resampledFrames() : nil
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
            let lipTask: Task<[String], Never>? = (settings.silentLab && reader != nil && lipClip != nil) ? Task.detached(priority: .userInitiated) {
                guard let reader, let lipClip else { return [] }
                return ((try? reader.read(lipClip)) ?? []).map(\.text).filter { !$0.isEmpty }
            } : nil
            var speechProblem: String?
            if mode != .silent {
                do {
                    let text = try await speech.hear(samples, language: language)
                    if !text.isEmpty { raw.append(text) }
                } catch SpeechError.language(let name) {
                    speechProblem = SpeechError.language(name).localizedDescription
                } catch {}
            }
            if let lipTask {
                if mode == .silent || raw.isEmpty {
                    // Lips are all we have (Silent mode, or mouthed words in Voice mode with the
                    // Silent mode experiment on): wait for them.
                    source = .lips
                    raw.append(contentsOf: await lipTask.value)
                } else {
                    lipTask.cancel()
                }
            }
            guard !raw.isEmpty else {
                if let speechProblem { show(.problem(speechProblem)); return }
                show(.problem(mode == .silent ? "I couldn't make out any words. Try moving your lips a little more."
                              : !settings.silentLab ? "I didn't hear anything. Check the microphone in Settings › Audio, or speak a little louder."
                              : reader == nil ? "I didn't hear anything. To dictate without sound, download the lip model in Models."
                                              : "I didn't hear anything, and couldn't read your lips. Face the camera in good light."))
                return
            }
            let speechSeconds = Date().timeIntervalSince(speechStart)
            phase = .polishing
            let cleanupStart = Date()
            let vocabulary = Vocabulary.load()
            var style: AppStyle = rawOnly ? .verbatim : OutputRules.style(for: snapshot?.bundleID, settings: settings)
            // A prompt picked with its own shortcut always runs, even in apps set to Exactly as said.
            if current.prompt != nil && style == .verbatim { style = .standard }
            if settings.removeFillers && style != .verbatim { raw = raw.map(Fillers.remove).filter { !$0.isEmpty } }
            if raw.isEmpty { show(.problem("Nothing to type.")); return }
            let preset = style == .verbatim ? nil : (current.prompt ?? settings.prompt(for: snapshot?.bundleID))
            let request = CleanupRequest(source: source, candidates: raw, words: vocabulary.allTerms, style: style, screen: snapshot,
                                         extra: preset?.instruction, keepFillers: !settings.removeFillers, language: language)
            var using = preset?.applied(to: settings) ?? settings
            // You asked for this prompt by its key, so it runs on short dictations too.
            if current.prompt != nil { using.skipShortCleanup = false }
            let cleaned = await Cleanup.runDetailed(request, settings: using)
            let cleanupSeconds = Date().timeIntervalSince(cleanupStart)
            if let problem = cleaned.problem {
                cleanupNote = cleaned.fellBack ? "Typed without cleanup · \(problem)" : "Cleaned by \(cleaned.engine) · \(problem)"
            } else {
                cleanupNote = nil
            }
            let text = style == .verbatim ? cleaned.text : SpokenFormatting.apply(vocabulary.apply(to: cleaned.text, lips: source == .lips))
            lastEngine = cleaned.engine
            guard !text.isEmpty else { show(.problem("Nothing to type.")); return }
            // You spoke but no clear words were heard. Say so, because lips alone get more words wrong.
            if mode != .silent && source == .lips && cleanupNote == nil { cleanupNote = "Couldn't hear you, so read your lips · \(text)" }
            let pasted = pasteResult(Typer.type(text, keepOnClipboard: settings.keepOnClipboard))
            if pasted {
                show(.typed(text))
                if style != .verbatim { corrections.watch(pasted: text, settings: settings) }
            }
            UsageStats.record(text: text, seconds: spoken)
            stats = UsageStats.load()

            // Learn: keep the mouth clip, labelled with what you said, if the face was tracked well.
            var clipID: String?
            var skipped = learns ? ClipSkip.video(hasFrames: stored != nil, faceShare: faceShare, heard: source == .speech) : nil
            if let stored, skipped == nil {
                let label = await self.label(raw[0], samples: samples, unseen: unseen, language: language)
                skipped = ClipSkip.words(label, lipsRead: lipsRead)
                if skipped == nil {
                    clipID = ClipStore.save(frames: stored.pixels, frameCount: stored.count,
                                            label: RulesCleanup.format(label, style: .verbatim), silent: false,
                                            language: language, startsLate: label != raw[0], face: stored.face)?.id
                    if clipID == nil { skipped = .notSaved }
                }
                clipCount = ClipStore.count
                if clipCount % 10 == 0 { checkLipReadiness() }
            }
            var record = SilentKit.Dictation(mode: mode.rawValue, raw: raw, text: text, engine: cleaned.engine,
                                             app: snapshot?.appName, clipID: clipID)
            record.clipSkipped = skipped
            record.cleanupProblem = cleaned.problem
            record.speechSeconds = speechSeconds
            record.cleanupSeconds = rawOnly ? nil : cleanupSeconds
            record.fellBack = cleaned.fellBack
            record.language = language
            last = record
            if settings.saveHistory { History.append(record, days: settings.historyDays) }
        }
    }

    /// The words the camera actually saw you say. When it started after the microphone, the opening
    /// words may not be in the video, so what follows is heard again on its own to find out.
    /// Empty when the words are too uncertain to learn from.
    private func label(_ heard: String, samples: [Float], unseen: Double, language: String) async -> String {
        guard unseen > 0.25 else { return heard }
        let rest = Array(samples.dropFirst(Int(unseen * 16_000)))
        guard let text = try? await speech.hear(rest, language: language) else { return "" }
        return LabelCheck.seen(heard, rest: settings.removeFillers ? Fillers.remove(text) : text) ?? ""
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
        if let id = record.clipID { ClipStore.fix(found.from, to: found.to, in: id) }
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
        // Only clips in a language the lip model reads (English for now) count.
        let readable = ClipStore.all().filter(\.readable)
        // Practice sentences are known in advance and often repeat your dictations, so they'd flatter it.
        // Silent readings are scored on their own.
        let unseen = learning.unseen(readable)
        var clips = Array(unseen.filter { $0.practice != true && !$0.silent }.suffix(20))
        if clips.count < (learning.adapterInstalled ? Learning.newClipsToCheck : 1) { clips = [] }
        var silent = Array(unseen.filter(\.silent).suffix(20))
        if silent.count < SilentCheck.minimum { silent = [] }
        guard !clips.isEmpty || !silent.isEmpty else { return }
        checkingLips = true
        let adapter = learning.adapterInstalled
        let total = ClipStore.count
        let version = learning.adapterVersion
        Task.detached(priority: .utility) { [clips, silent] in
            /// The average score and how many clips it's from, or nil when none could be opened.
            func score(_ clips: [LipClip]) -> (accuracy: Double, tested: Int)? {
                var scores: [Double] = []
                for clip in clips {
                    guard let frames = ClipStore.frames(clip),
                          let input = ClipBuilder.clip(fromStored: frames, face: ClipStore.face(clip), count: clip.frameCount) else { continue }
                    // A clip nothing could be read from counts as 0.
                    let best = (try? reader.read(input))?.first?.text ?? ""
                    scores.append(Learning.wordAccuracy(reference: clip.label, hypothesis: best))
                }
                return scores.isEmpty ? nil : (scores.reduce(0, +) / Double(scores.count), scores.count)
            }
            let spoken = score(clips), quiet = score(silent)
            await MainActor.run {
                var state = Learning.load()
                if let spoken {
                    state.history.append(LipReadiness(date: Date(), clips: total, wordAccuracy: spoken.accuracy, adapter: adapter, tested: spoken.tested))
                }
                // Skip it if another model was installed meanwhile: the score isn't that model's.
                if let quiet, state.adapterInstalled == adapter, state.adapterVersion == version {
                    state.silentCheck = SilentCheck(date: Date(), wordAccuracy: quiet.accuracy, tested: quiet.tested)
                }
                Learning.save(state)
                self.learning = state
                self.checkingLips = false
            }
        }
    }

    /// Tunes the lip model to you with every dictation saved so far. Runs on this Mac only.
    func tuneLips() {
        guard tuningTask == nil, let folder = Self.lipModelFolder() else { return }
        tuningProblem = nil
        tuning = TuningProgress(step: "Getting ready", done: 0)
        var state = Learning.load()
        state.tuningStarted = Date()
        Learning.save(state)
        learning = state
        tuningTask = Task.detached(priority: .utility) { [weak self, state] in
            // Keeps the Mac from sleeping halfway, even when the screen is off.
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Tuning the lip model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let outcome: Result<TuningResult, Error>
            do {
                outcome = .success(try await LipTuner.run(folder: folder, state: state) {
                    await MainActor.run { [weak self] in self?.recording ?? false }
                } progress: { p in
                    Task { @MainActor [weak self] in if self?.tuning != nil { self?.tuning = p } }
                })
            } catch { outcome = .failure(error) }
            await self?.finishTuning(outcome)
        }
    }

    func cancelTuning() { tuningTask?.cancel() }

    private func finishTuning(_ outcome: Result<TuningResult, Error>) {
        tuning = nil
        tuningTask = nil
        switch outcome {
        case .success(let result):
            var state = Learning.load()
            state.lastTuning = result
            Learning.save(state)
            learning = state
            if result.kept { loadLipModel { if $0.secondReaderReady { $0.checkLipReadiness() } } }
        case .failure(let error):
            if !(error is CancellationError) { tuningProblem = error.localizedDescription }
        }
    }

    /// New dictations still needed before a tuned model can be checked. 0 means it can be checked now.
    var clipsUntilCheck: Int {
        guard learning.adapterInstalled else { return 0 }
        return max(0, Learning.newClipsToCheck - learning.unseen(ClipStore.all().filter { $0.readable && $0.practice != true && !$0.silent }).count)
    }

    /// Silent readings still needed before Silent mode can be scored fairly. 0 means it can be now.
    var silentReadingsUntilCheck: Int {
        max(0, SilentCheck.minimum - learning.unseen(ClipStore.all().filter { $0.readable && $0.silent }).count)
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

    // MARK: Reading practice

    /// Nothing is being dictated, so practice can use the camera and mic.
    var isIdle: Bool { !recording && (phase == .idle || isFinished) }

    /// Stops any dictation and pauses the shortcuts, so only practice uses the camera and mic.
    func startPractice() {
        cancel()
        shortcutsPaused = true
    }

    /// What the voice model hears in a practice recording. nil when it can't listen right now.
    func hear(_ samples: [Float], language: String) async -> String? {
        guard speechReady else { return nil }
        return try? await speech.transcribe(samples, language: language)
    }

    // MARK: Voice score

    /// The model that hears `language` right now.
    func voiceModel(for language: String) async -> String? {
        switch await speech.route(for: language) {
        case .model(let id): return id
        case .apple: return "apple-speech"
        case .unavailable: return nil
        }
    }

    /// What a dictation would say, before AI cleanup. nil when the voice model can't listen.
    func hearForScore(_ samples: [Float], language: String) async -> String? {
        guard speechReady else { return nil }
        return await VoiceScorer.heard(samples, by: speech, language: language, vocabulary: Vocabulary.load())
    }

    func copyLast() {
        guard let text = last?.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func refreshStats() { stats = UsageStats.load() }

    /// Paste last, from the menu bar: hand focus back to the app you came from, then paste there.
    func pasteLast(into app: NSRunningApplication?) {
        guard last != nil, !recording else { return }
        app?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.repaste() }
    }

    /// Copies any dictation, from the menu bar's Recent list.
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Puts a microphone first in the order (the menu bar's Microphone list).
    func useMicrophone(_ uid: String) {
        update { s in
            var order = AudioDevices.order(priority: s.micPriority)
            order.removeAll { $0 == uid }
            s.micPriority = [uid] + order
            s.micUID = nil
        }
    }

    private func repaste() {
        guard let text = last?.text, !recording else { return }
        _ = pasteResult(Typer.type(text, keepOnClipboard: settings.keepOnClipboard))
    }

    /// Paste problems are explained in the pill; the text is always on the clipboard.
    @discardableResult
    private func pasteResult(_ outcome: Typer.Outcome) -> Bool {
        switch outcome {
        case .pasted:
            pasteBlocked = false
            return true
        case .needsAccessibility:
            show(.problem(Typer.accessibilityMessage), action: .permission(.accessibility))
            return false
        case .blockedByMacOS:
            pasteBlocked = true
            show(.problem(Typer.blockedMessage), action: .permission(.paste))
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

    private func show(_ phase: Phase, action: PillAction? = nil) {
        resetWork?.cancel()
        self.phase = phase
        if case .problem = phase { problemAction = action } else { problemAction = nil }
        let work = DispatchWorkItem { [weak self] in self?.phase = .idle; self?.problemAction = nil }
        resetWork = work
        let wait: Double
        switch phase {
        case .idle: wait = 0
        case .problem: wait = 5
        default: wait = 2.5
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    // MARK: Pill buttons

    /// ✕ in the pill: stop listening and type nothing.
    func pillCancel() { cancel() }

    /// ✓ in the pill: stop listening and type what was heard.
    func pillFinish() { if recording { finish() } }

    /// The problem's button in the pill.
    func pillAction() {
        guard let action = problemAction else { return }
        resetWork?.cancel()
        phase = .idle
        problemAction = nil
        switch action {
        case .permission(let p): Task { await p.request() }
        case .openPage(let page):
            NotificationCenter.default.post(name: .openMainWindow, object: nil)
            DispatchQueue.main.async { NotificationCenter.default.post(name: .openMainPage, object: page.rawValue) }
        case .retryPaste: repaste()
        }
    }

    private func receive(_ crop: MouthCrop?) {
        guard recording else { return }
        framesSeen += 1
        faceVisible = crop != nil
        if cutOff != crop?.cutOff { cutOff = crop?.cutOff }
        guard let crop else { return }
        if clip.crops.isEmpty && settings.playSounds && settings.inputMode == .silent { Chime.start() }
        clip.add(crop)
        mouth = Self.image(crop)
    }

    static func image(_ crop: MouthCrop) -> CGImage? {
        let side = MouthCrop.side
        guard let provider = CGDataProvider(data: Data(crop.preview ?? crop.pixels) as CFData) else { return nil }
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

/// The single button a pill problem can offer.
enum PillAction: Equatable {
    case permission(Permission)
    case openPage(MainWindow.Page)
    case retryPaste

    var label: String {
        switch self {
        case .permission: return "Open Settings"
        case .openPage(let page): return "Open \(page.title)"
        case .retryPaste: return "Retry"
        }
    }
}
