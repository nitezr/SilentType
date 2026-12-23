import Foundation

/// The key you press to dictate.
public enum DictationKey: String, Codable, CaseIterable, Sendable {
    case rightOption, rightCommand, rightShift, rightControl, leftOption, function, custom

    public var label: String {
        switch self {
        case .rightOption: return "Right Option ⌥"
        case .rightCommand: return "Right Command ⌘"
        case .rightShift: return "Right Shift ⇧"
        case .rightControl: return "Right Control ⌃"
        case .leftOption: return "Left Option ⌥"
        case .function: return "Fn / Globe 🌐"
        case .custom: return "Custom key…"
        }
    }

    public var short: String {
        switch self {
        case .rightOption: return "right ⌥"
        case .rightCommand: return "right ⌘"
        case .rightShift: return "right ⇧"
        case .rightControl: return "right ⌃"
        case .leftOption: return "left ⌥"
        case .function: return "fn"
        case .custom: return "custom key"
        }
    }

    /// The hardware key code, for the fixed choices.
    public var keyCode: Int? {
        switch self {
        case .rightOption: return 61
        case .leftOption: return 58
        case .rightCommand: return 54
        case .rightShift: return 60
        case .rightControl: return 62
        case .function: return 63
        case .custom: return nil
        }
    }
}

/// A single key you hold to dictate, recorded from the keyboard ("Custom key…").
public struct HoldKey: Codable, Equatable, Hashable, Sendable {
    public var keyCode: Int
    public var label: String

    public init(keyCode: Int, label: String) {
        self.keyCode = keyCode
        self.label = label
    }

    /// Modifier keys report presses as flag changes; every other key as key down / key up.
    /// The key's name in a small space: "Right ⌘".
    public static func shortName(_ keyCode: Int) -> String? {
        guard let name = modifierNames[keyCode] else { return functionKeyNames[keyCode] }
        if keyCode == 63 { return "Fn 🌐" }
        let parts = name.split(separator: " ")
        return "\(parts[0]) \(parts[parts.count - 1])"
    }

    public static let modifierNames: [Int: String] = [
        54: "Right Command ⌘", 55: "Left Command ⌘", 56: "Left Shift ⇧", 60: "Right Shift ⇧",
        58: "Left Option ⌥", 61: "Right Option ⌥", 59: "Left Control ⌃", 62: "Right Control ⌃", 63: "Fn / Globe 🌐",
    ]
    public var isModifier: Bool { Self.modifierNames[keyCode] != nil }

    /// Keys that can't be used: holding them would type, or they already have a job SilentType needs.
    public static func refusal(_ keyCode: Int) -> String? {
        switch keyCode {
        case 53: return "Esc cancels a dictation, so it can't start one."
        case 57: return "Caps Lock can't be held like other keys."
        case 36, 76: return "Return would add a new line every time you dictate."
        case 48: return "Tab would move the cursor every time you dictate."
        case 49: return "Space would type a space every time you dictate."
        case 51, 117: return "Delete would erase text every time you dictate."
        case 123, 124, 125, 126: return "Arrow keys would move the cursor every time you dictate."
        default: break
        }
        if modifierNames[keyCode] != nil || functionKeyNames[keyCode] != nil { return nil }
        return "That key types a character. Pick a modifier key (like Right Shift) or an F-key."
    }

    /// A gentle warning for keys that work but may clash with something.
    public static func warning(_ keyCode: Int) -> String? {
        switch keyCode {
        case 55: return "Left ⌘ is used in most shortcuts. Pressing another key while you hold it cancels the dictation."
        case 56: return "Left ⇧ is used for capital letters. Pressing another key while you hold it cancels the dictation."
        case 59: return "Left ⌃ is used in some shortcuts. Pressing another key while you hold it cancels the dictation."
        default: break
        }
        if let f = functionKeyNames[keyCode], ![105, 107, 113, 106, 64, 79, 80, 90].contains(keyCode), !f.isEmpty {
            return "\(f) may still do its usual job (like brightness or volume). F13 and up are safest."
        }
        return nil
    }

    public static let functionKeyNames: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
    ]

    public static func name(_ keyCode: Int) -> String? { modifierNames[keyCode] ?? functionKeyNames[keyCode] }
}

/// A key with modifiers, recorded from the keyboard (for example ⌥⇧V).
public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    public static let command: UInt = 1, option: UInt = 2, control: UInt = 4, shift: UInt = 8

    public var keyCode: Int
    public var modifiers: UInt
    /// The key's character as typed, for display (V, Space, F5).
    public var key: String

    public init(keyCode: Int, modifiers: UInt, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    public var label: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.command != 0 { s += "⌘" }
        return s + key
    }

    /// One key on its own, such as Right ⌘ or F5. It can be held, like the dictation key.
    public var isSingleKey: Bool { modifiers == 0 }

    /// A single key for a prompt.
    public static func single(_ keyCode: Int) -> KeyCombo? {
        HoldKey.shortName(keyCode).map { KeyCombo(keyCode: keyCode, modifiers: 0, key: $0) }
    }

    /// Why a key can't start a prompt on its own, if it can't.
    public static func singleKeyRefusal(_ keyCode: Int) -> String? {
        if [55, 56, 59].contains(keyCode) { return "That key is part of too many shortcuts. Use the one on the right." }
        return HoldKey.refusal(keyCode)
    }

    public static let pasteLastDefault = KeyCombo(keyCode: 9, modifiers: option | shift, key: "V")

    /// Common macOS shortcuts SilentType should not take over.
    public static let reserved: [KeyCombo: String] = [
        KeyCombo(keyCode: 49, modifiers: command, key: "Space"): "Spotlight",
        KeyCombo(keyCode: 49, modifiers: control, key: "Space"): "input source switching",
        KeyCombo(keyCode: 48, modifiers: command, key: "Tab"): "the app switcher",
        KeyCombo(keyCode: 8, modifiers: command, key: "C"): "Copy",
        KeyCombo(keyCode: 9, modifiers: command, key: "V"): "Paste",
        KeyCombo(keyCode: 7, modifiers: command, key: "X"): "Cut",
        KeyCombo(keyCode: 6, modifiers: command, key: "Z"): "Undo",
        KeyCombo(keyCode: 0, modifiers: command, key: "A"): "Select All",
        KeyCombo(keyCode: 12, modifiers: command, key: "Q"): "Quit",
        KeyCombo(keyCode: 13, modifiers: command, key: "W"): "Close Window",
        KeyCombo(keyCode: 1, modifiers: command, key: "S"): "Save",
    ]

    /// Who already uses this combo, if anyone. Compares key and modifiers, not the label.
    public static func conflict(_ c: KeyCombo, others: [String: KeyCombo?]) -> String? {
        for (name, o) in others where o.map({ $0.keyCode == c.keyCode && $0.modifiers == c.modifiers }) == true {
            return "SilentType's \(name) shortcut"
        }
        return reserved.first { $0.key.keyCode == c.keyCode && $0.key.modifiers == c.modifiers }.map { "macOS \($0.value)" }
    }
}

/// How the dictation key works: hold it while you talk, tap it to start and stop, or both.
public enum KeyMode: String, Codable, CaseIterable, Sendable {
    case both, hold, tap

    public var label: String {
        switch self {
        case .both: return "Hold or tap"
        case .hold: return "Hold to talk"
        case .tap: return "Tap to start and stop"
        }
    }

    /// One line explaining what the key does, with the key's name in it.
    public func hint(_ key: String) -> String {
        switch self {
        case .both: return "Hold \(key) while you talk and let go to finish. Or tap it once to start hands-free and tap again to stop."
        case .hold: return "Hold \(key) while you talk and let go to finish."
        case .tap: return "Tap \(key) once to start and tap it again to stop."
        }
    }

    /// Short status line, e.g. for the menu bar.
    public func shortHint(_ key: String) -> String {
        switch self {
        case .both: return "Hold or tap \(key) to dictate"
        case .hold: return "Hold \(key) to dictate"
        case .tap: return "Tap \(key) to dictate"
        }
    }
}

/// How SilentType hears you.
public enum InputMode: String, Codable, CaseIterable, Sendable {
    /// Speech recognition types the text. The camera watches your lips so SilentType can learn them.
    case voice
    /// No sound at all: the lip model types the text. An experiment, turned on in Labs.
    case silent

    public var label: String {
        switch self {
        case .voice: return "Voice"
        case .silent: return "Silent"
        }
    }

    public var explanation: String {
        switch self {
        case .voice: return "Speak, and your words are typed at your cursor."
        case .silent: return "Just move your lips. No sound needed."
        }
    }
}

/// Which on-device model tidies the text. Nothing ever leaves this Mac.
public enum CleanupEngine: String, Codable, CaseIterable, Sendable {
    case automatic, appleIntelligence, s1Mini, ollama, openAI, anthropic, off

    public var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .appleIntelligence: return "Apple Intelligence"
        case .s1Mini: return "S1-mini (built in)"
        case .ollama: return "Ollama (local)"
        case .openAI: return "OpenAI (cloud, your key)"
        case .anthropic: return "Anthropic (cloud, your key)"
        case .off: return "Off"
        }
    }

    public var explanation: String {
        switch self {
        case .automatic: return "Apple Intelligence first, then S1-mini or Ollama if Apple can't. Never uses the cloud."
        case .appleIntelligence: return "Apple's on-device model. Built into macOS, no download."
        case .s1Mini: return "Superwhisper's tiny cleanup model, running inside SilentType. Downloads once (484 MB) when you click Download."
        case .ollama: return "Any model you have in Ollama on this Mac. SilentType only downloads one when you click Download."
        case .openAI: return "Sends the recognised text and your vocabulary (never audio, video or your screen) to OpenAI with your own API key."
        case .anthropic: return "Sends the recognised text and your vocabulary (never audio, video or your screen) to Anthropic with your own API key."
        case .off: return "Types exactly what was recognised, with basic capitals and punctuation."
        }
    }
}

/// Everything you can change in SilentType, stored as JSON so the command-line tool and AI agents
/// can read and change it too.
public struct Settings: Codable, Equatable, Sendable {
    public var dictationKey: DictationKey = .rightOption
    /// The key recorded for "Custom key…".
    public var customKey: HoldKey?

    /// The dictation key as people read it ("Right Shift ⇧", or the custom key's name).
    public var dictationKeyLabel: String {
        dictationKey == .custom ? (customKey?.label ?? "your dictation key") : dictationKey.label
    }

    /// The key code the hotkey watches, or nil when "Custom key…" has no key recorded yet.
    public var dictationKeyCode: Int? {
        dictationKey == .custom ? customKey?.keyCode : dictationKey.keyCode
    }
    /// Hold, tap, or both (the default).
    public var keyMode: KeyMode = .both
    /// Starts a dictation that is typed exactly as said, with no AI cleanup. Off until set.
    public var rawShortcut: KeyCombo?
    /// Pastes the last dictation again. nil turns it off.
    public var pasteLastShortcut: KeyCombo? = KeyCombo.pasteLastDefault
    public var inputMode: InputMode = .voice {
        // Choosing Silent, from the app or the command line, also turns the experiment on.
        didSet { if inputMode == .silent { silentLab = true } }
    }
    /// The Silent mode experiment in Labs. Off, SilentType only ever types what it hears.
    public var silentLab = false {
        didSet { if !silentLab { inputMode = .voice } }
    }
    /// Read lips with FLARE as well as the main lip model, once it has been downloaded.
    public var secondLipReader = false
    /// Languages you dictate in (BCP-47, such as "en-US"). The first is your main language.
    /// English only by default; up to two. See `Languages`.
    public var languages: [String] = [Languages.english] { didSet { if languages != Languages.normalised(languages) { languages = Languages.normalised(languages) } } }
    /// Starts a dictation in your second language. Press once to start, again to finish. Off until set.
    public var secondLanguageShortcut: KeyCombo?
    /// Per-app language, keyed by bundle identifier. Missing means your main language.
    public var appLanguages: [String: String] = [:]
    /// Speech model id from `ModelCatalog`.
    /// Apple's built-in speech until the user downloads a model they prefer.
    public var voiceModel = "apple-speech"
    /// AVCaptureDevice unique ID; nil picks the Mac's built-in camera.
    public var cameraID: String?
    /// Core Audio UID of the chosen microphone; nil follows the system default.
    public var micUID: String?
    /// Microphones in the order the user prefers (Core Audio UIDs). The first one that is
    /// connected is used. Empty means SilentType's own order: built-in, wired, iPhone, Bluetooth.
    public var micPriority: [String] = []
    /// Last known names for the microphones in micPriority, so unplugged ones still show by name.
    public var micNames: [String: String] = [:]
    public var playSounds = true
    /// Shows your words in the pill while you talk.
    public var liveDraft = true
    /// Watch your lips during voice dictation and keep small mouth clips to learn from.
    public var learnLips = true
    /// Tune the lip model again every 24 hours when there are new clips to learn from.
    public var autoTune = true
    /// Read the app and the text around your cursor so cleanup fits what you're writing.
    public var screenContext = true
    public var showPreview = true
    public var pillStyle: PillStyle = .classic
    public var pillPosition: PillPosition = .bottom
    /// Notice when you fix a word SilentType typed and learn the right spelling.
    public var learnCorrections = true
    /// Ask before adding a learned spelling to Vocabulary (off adds it straight away).
    public var askBeforeLearning = true
    /// Leave each dictation on the clipboard after pasting (off puts back what you had copied).
    public var keepOnClipboard = false
    public var cleanup: CleanupEngine = .appleIntelligence
    public var ollamaModel = "qwen3:4b-instruct"
    public var ollamaURL = "http://127.0.0.1:11434"
    public var openAIModel = "gpt-6-luna"
    public var anthropicModel = "claude-haiku-5-5"
    /// Per-app writing style, keyed by bundle identifier. Overrides `OutputRules.defaults`.
    public var appStyles: [String: AppStyle] = [:]
    /// Saved AI prompts, such as "Make it concise".
    public var prompts: [PromptPreset] = PromptPreset.builtIn
    /// Prompt used in every app without its own. nil means none.
    public var defaultPrompt: String?
    /// Per-app prompt, keyed by bundle identifier. "none" turns the default off for that app.
    public var appPrompts: [String: String] = [:]
    /// Apps listed under Prompts › Dictation key, in order. nil until the list is first edited:
    /// then the built-in starter styles (Slack casual, Mail formal, Xcode code…) apply.
    public var modeApps: [String]?
    /// Drop um, uh, erm and hmm before cleanup.
    public var removeFillers = true
    /// Seconds cleanup may take before SilentType types the text without it.
    public var cleanupDeadline: Double = 4
    /// Type dictations under four words straight away, without AI cleanup.
    public var skipShortCleanup = true
    /// What happens to music and videos while you dictate.
    public var mediaAction: MediaAction = .pause
    /// Apps SilentType never reads context from (bundle identifiers).
    public var privateApps: [String] = OutputRules.defaultPrivateApps
    public var saveHistory = true
    public var historyDays = 7
    public var launchAtLogin = true
    public var finishedWelcome = false

    public init() {}

    public init(from decoder: Decoder) throws {
        // Missing keys keep their defaults, so older files and hand edits never break.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: k)) ?? fallback }
        dictationKey = v(.dictationKey, d.dictationKey)
        customKey = try? c.decodeIfPresent(HoldKey.self, forKey: .customKey)
        keyMode = v(.keyMode, d.keyMode)
        rawShortcut = (try? c.decodeIfPresent(KeyCombo.self, forKey: .rawShortcut)) ?? nil
        pasteLastShortcut = c.contains(.pasteLastShortcut) ? ((try? c.decodeIfPresent(KeyCombo.self, forKey: .pasteLastShortcut)) ?? nil) : d.pasteLastShortcut
        // "hybrid" was Whisper mode, which typed the same words as Voice. It reads as Voice now.
        inputMode = v(.inputMode, d.inputMode)
        silentLab = v(.silentLab, d.silentLab) || inputMode == .silent
        secondLipReader = v(.secondLipReader, d.secondLipReader)
        languages = Languages.normalised(v(.languages, d.languages))
        secondLanguageShortcut = (try? c.decodeIfPresent(KeyCombo.self, forKey: .secondLanguageShortcut)) ?? nil
        appLanguages = v(.appLanguages, d.appLanguages)
        voiceModel = v(.voiceModel, d.voiceModel)
        cameraID = try? c.decode(String.self, forKey: .cameraID)
        micUID = try? c.decode(String.self, forKey: .micUID)
        micPriority = v(.micPriority, d.micPriority)
        micNames = v(.micNames, d.micNames)
        // Older builds had one chosen mic: keep it as the first choice.
        if micPriority.isEmpty, let micUID { micPriority = [micUID] }
        playSounds = v(.playSounds, d.playSounds)
        liveDraft = v(.liveDraft, d.liveDraft)
        learnLips = v(.learnLips, d.learnLips)
        autoTune = v(.autoTune, d.autoTune)
        screenContext = v(.screenContext, d.screenContext)
        showPreview = v(.showPreview, d.showPreview)
        pillStyle = v(.pillStyle, d.pillStyle)
        pillPosition = v(.pillPosition, d.pillPosition)
        learnCorrections = v(.learnCorrections, d.learnCorrections)
        askBeforeLearning = v(.askBeforeLearning, d.askBeforeLearning)
        keepOnClipboard = v(.keepOnClipboard, d.keepOnClipboard)
        cleanup = v(.cleanup, d.cleanup)
        openAIModel = v(.openAIModel, d.openAIModel)
        anthropicModel = v(.anthropicModel, d.anthropicModel)
        ollamaModel = v(.ollamaModel, d.ollamaModel)
        ollamaURL = v(.ollamaURL, d.ollamaURL)
        appStyles = v(.appStyles, d.appStyles)
        privateApps = v(.privateApps, d.privateApps)
        prompts = v(.prompts, d.prompts)
        defaultPrompt = try? c.decode(String.self, forKey: .defaultPrompt)
        appPrompts = v(.appPrompts, d.appPrompts)
        modeApps = (try? c.decodeIfPresent([String].self, forKey: .modeApps)) ?? nil
        removeFillers = v(.removeFillers, d.removeFillers)
        cleanupDeadline = v(.cleanupDeadline, d.cleanupDeadline)
        skipShortCleanup = v(.skipShortCleanup, d.skipShortCleanup)
        mediaAction = v(.mediaAction, d.mediaAction)
        saveHistory = v(.saveHistory, d.saveHistory)
        historyDays = v(.historyDays, d.historyDays)
        launchAtLogin = v(.launchAtLogin, d.launchAtLogin)
        finishedWelcome = v(.finishedWelcome, d.finishedWelcome)
    }

    /// Your main language.
    public var primaryLanguage: String { languages.first ?? Languages.english }
    /// Your second language, if you picked one.
    public var secondLanguage: String? { languages.count > 1 ? languages[1] : nil }

    /// The language a dictation uses: a shortcut's language first, then the prompt's, then the
    /// app's, then your main language. Anything you no longer have picked falls back to the main one.
    public func language(for bundleID: String?, prompt: PromptPreset? = nil, forced: String? = nil) -> String {
        let pick = forced ?? prompt?.language ?? bundleID.flatMap { appLanguages[$0] } ?? primaryLanguage
        return languages.contains(pick) ? pick : primaryLanguage
    }

    /// Every recordable SilentType shortcut, by name, to check new ones for clashes.
    public var namedShortcuts: [String: KeyCombo?] {
        var all: [String: KeyCombo?] = ["dictate without cleanup": rawShortcut, "paste last": pasteLastShortcut]
        if let second = secondLanguage { all["dictate in \(Languages.name(second))"] = secondLanguageShortcut }
        for p in prompts where p.shortcut != nil { all["\u{201C}\(p.name)\u{201D} prompt"] = p.shortcut }
        return all
    }

    /// True when a prompt's own key is also the dictation key. The dictation key wins.
    public func keyClash(_ p: PromptPreset) -> Bool {
        guard let c = p.shortcut, c.isSingleKey else { return false }
        return c.keyCode == dictationKeyCode
    }

    /// Every AI that dictations may use: the cleanup setting and each prompt's own.
    public var cleanupEnginesInUse: Set<CleanupEngine> { Set([cleanup] + prompts.compactMap(\.engine)) }

    /// The prompt for an app: its own, else the default. nil when none applies.
    public func prompt(for bundleID: String?) -> PromptPreset? {
        let id = bundleID.flatMap { appPrompts[$0] } ?? defaultPrompt
        guard let id, id != "none" else { return nil }
        return prompts.first { $0.id == id }
    }

    public static func load() -> Settings { Store.load(Settings.self, from: Store.settingsFile) ?? Settings() }
    public func save() throws { try Store.save(self, to: Store.settingsFile) }

    /// The Ollama address, but only if it points at this Mac. SilentType never talks to other machines.
    public var localOllamaURL: String? {
        guard let host = URL(string: ollamaURL)?.host?.lowercased() else { return nil }
        return ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) ? ollamaURL : nil
    }

    /// Sets one setting from text, for the command line and MCP. Returns a message on bad input.
    public mutating func set(_ key: String, to value: String) -> String? {
        func bool() -> Bool? { ["true", "yes", "on", "1"].contains(value.lowercased()) ? true
            : ["false", "no", "off", "0"].contains(value.lowercased()) ? false : nil }
        func pick<E: RawRepresentable & CaseIterable>(_: E.Type) -> E? where E.RawValue == String { E(rawValue: value) }
        func bad<E: RawRepresentable & CaseIterable>(_: E.Type) -> String where E.RawValue == String {
            "\(key) must be one of \(E.allCases.map(\.rawValue).joined(separator: ", "))"
        }
        switch key {
        case "dictationKey": guard let x = pick(DictationKey.self) else { return bad(DictationKey.self) }; dictationKey = x
        case "keyMode": guard let x = pick(KeyMode.self) else { return bad(KeyMode.self) }; keyMode = x
        case "inputMode": guard let x = pick(InputMode.self) else { return bad(InputMode.self) }; inputMode = x
        case "cleanup": guard let x = pick(CleanupEngine.self) else { return bad(CleanupEngine.self) }; cleanup = x
        case "mediaAction": guard let x = pick(MediaAction.self) else { return bad(MediaAction.self) }; mediaAction = x
        case "pillStyle": guard let x = pick(PillStyle.self) else { return bad(PillStyle.self) }; pillStyle = x
        case "pillPosition": guard let x = pick(PillPosition.self) else { return bad(PillPosition.self) }; pillPosition = x
        case "defaultPrompt":
            if value.isEmpty || value == "none" { defaultPrompt = nil; break }
            guard let p = prompts.first(where: { $0.id == value || $0.name.lowercased() == value.lowercased() }) else {
                return "defaultPrompt must be none or one of \(prompts.map(\.id).joined(separator: ", "))"
            }
            defaultPrompt = p.id
        case "languages":
            guard let ids = Languages.parse(value) else {
                return "languages must be one or two of \(Languages.all.map(\.id).joined(separator: ", ")), separated by a comma (the first is your main language)"
            }
            languages = ids
        case "voiceModel":
            guard ModelCatalog.voice.contains(where: { $0.id == value }) else {
                return "voiceModel must be one of \(ModelCatalog.voice.map(\.id).joined(separator: ", "))"
            }
            voiceModel = value
        case "cameraID": cameraID = value.isEmpty || value == "auto" ? nil : value
        case "micUID": micUID = value.isEmpty || value == "auto" ? nil : value
        case "ollamaModel": ollamaModel = value
        case "openAIModel": openAIModel = value
        case "anthropicModel": anthropicModel = value
        case "ollamaURL":
            var copy = self; copy.ollamaURL = value
            guard copy.localOllamaURL != nil else { return "ollamaURL must point at this Mac (127.0.0.1 or localhost)" }
            ollamaURL = value
        case "historyDays":
            guard let n = Int(value), (0...365).contains(n) else { return "historyDays must be 0 to 365" }
            historyDays = n
        case "silentLab", "secondLipReader", "learnLips", "autoTune", "screenContext", "showPreview", "saveHistory", "launchAtLogin", "playSounds", "liveDraft", "removeFillers", "learnCorrections", "askBeforeLearning", "keepOnClipboard":
            guard let b = bool() else { return "\(key) must be true or false" }
            switch key {
            case "silentLab": silentLab = b
            case "secondLipReader": secondLipReader = b
            case "learnLips": learnLips = b
            case "autoTune": autoTune = b
            case "screenContext": screenContext = b
            case "showPreview": showPreview = b
            case "saveHistory": saveHistory = b
            case "playSounds": playSounds = b
            case "liveDraft": liveDraft = b
            case "removeFillers": removeFillers = b
            case "learnCorrections": learnCorrections = b
            case "askBeforeLearning": askBeforeLearning = b
            case "keepOnClipboard": keepOnClipboard = b
            default: launchAtLogin = b
            }
        default:
            return "Unknown setting \(key). Known: \(Self.editableKeys.joined(separator: ", "))"
        }
        return nil
    }

    public static let editableKeys = ["dictationKey", "keyMode", "inputMode", "silentLab", "secondLipReader", "languages", "voiceModel", "cameraID", "micUID", "playSounds", "liveDraft",
                                      "learnLips", "autoTune", "screenContext", "showPreview", "cleanup", "ollamaModel", "openAIModel", "anthropicModel",
                                      "ollamaURL", "saveHistory", "historyDays", "launchAtLogin",
                                      "removeFillers", "learnCorrections", "askBeforeLearning", "keepOnClipboard", "mediaAction", "pillStyle", "pillPosition", "defaultPrompt"]
}

/// The cloud models offered in pickers. Anything else can still be typed as "Other…".
public enum CloudModels {
    public static let openAI = ["gpt-6-luna", "gpt-6-luna-mini", "gpt-6"]
    public static let anthropic = ["claude-haiku-5-5", "claude-sonnet-5-6", "claude-opus-5-6"]
    public static func list(for engine: CleanupEngine) -> [String] {
        switch engine {
        case .openAI: return openAI
        case .anthropic: return anthropic
        default: return []
        }
    }
}
