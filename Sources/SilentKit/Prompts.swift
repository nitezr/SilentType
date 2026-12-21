import Foundation

/// A reusable instruction for the AI cleanup step, such as "Make it concise".
public struct PromptPreset: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var instruction: String
    /// The AI this prompt uses. nil follows the Cleanup setting.
    public var engine: CleanupEngine?
    /// Model for that AI. nil or empty uses its default.
    public var model: String?
    /// The language you dictate in with this prompt. nil follows the app, then your main language.
    public var language: String?
    /// Starts a dictation with this prompt from anywhere. Press once to start, again to finish.
    public var shortcut: KeyCombo?

    public init(id: String = UUID().uuidString, name: String, instruction: String, engine: CleanupEngine? = nil, model: String? = nil,
                language: String? = nil, shortcut: KeyCombo? = nil) {
        self.id = id
        self.name = name
        self.instruction = instruction
        self.engine = engine
        self.model = model
        self.language = language
        self.shortcut = shortcut
    }

    /// Settings with this prompt's AI and model swapped in.
    public func applied(to settings: Settings) -> Settings {
        guard let engine else { return settings }
        var s = settings
        s.cleanup = engine
        if let m = model?.trimmingCharacters(in: .whitespaces), !m.isEmpty {
            switch engine {
            case .ollama: s.ollamaModel = m
            case .openAI: s.openAIModel = m
            case .anthropic: s.anthropicModel = m
            default: break
            }
        }
        return s
    }

    public static let builtIn: [PromptPreset] = [
        PromptPreset(id: "grammar", name: "Fix grammar only",
                     instruction: "Only fix grammar, spelling and punctuation. Do not reword anything."),
        PromptPreset(id: "concise", name: "Make it concise",
                     instruction: "Make it shorter and clearer. Keep every fact and request."),
        PromptPreset(id: "bullets", name: "Bullet points",
                     instruction: "Turn it into a short bulleted list, one idea per line, each line starting with \u{2022}."),
        PromptPreset(id: "email", name: "Polished email",
                     instruction: "Write it as a clear, friendly, professional email body. No subject line and no signature."),
        PromptPreset(id: "ai-prompt", name: "Prompt for an AI",
                     instruction: "Rewrite it as a clear, specific instruction for an AI assistant. Keep every requirement the person gave."),
    ]
}

/// How the dictation pill looks.
public enum PillStyle: String, Codable, CaseIterable, Sendable {
    case camera, cameraOnly, classic, compact, dot

    public var label: String {
        switch self {
        case .camera: return "Camera"
        case .cameraOnly: return "Camera only"
        case .classic: return "Classic"
        case .compact: return "Compact"
        case .dot: return "Dot"
        }
    }

    public var explanation: String {
        switch self {
        case .camera: return "Your live mouth picture in a small round pill, with your words as you talk. The ring turns amber if it can't see your lips."
        case .cameraOnly: return "Your live mouth picture and the sound meter. No words."
        case .classic: return "A pill with a sound meter and your words as you talk."
        case .compact: return "A small pill with only the sound meter."
        case .dot: return "Just a dot that pulses while SilentType listens."
        }
    }
}

/// Where the pill sits on screen.
public enum PillPosition: String, Codable, CaseIterable, Sendable {
    case bottom, top

    public var label: String { self == .bottom ? "Bottom of the screen" : "Top, under the menu bar" }
}

/// What to do with music and videos while you dictate.
public enum MediaAction: String, Codable, CaseIterable, Sendable {
    case pause, lower, keep

    public var label: String {
        switch self {
        case .pause: return "Pause, then resume"
        case .lower: return "Lower the volume"
        case .keep: return "Leave it playing"
        }
    }
}

/// Drops spoken fillers (um, uh, erm, hmm) before cleanup, so even rules-only cleanup removes them.
public enum Fillers {
    public static let words = ["um", "uh", "erm", "er", "ah", "hmm", "mm"]

    public static func remove(_ text: String) -> String {
        var s = text
        let rules: [(String, String)] = [
            // um, umm, uh, uhh, erm, er, ah, hmm, mm, with an optional comma after
            (#"(?i)(?<![\p{L}'])(?:u+m+|u+h+|e+r+m+|e+r+|a+h+|h+m+|m{2,})(?![\p{L}'])[,.]?"#, ""),
            // ", you know," in the middle of a sentence
            (#"(?i),\s*you know\s*,"#, ","),
            (#"(?i)(?<![\p{L}])you know,\s*"#, ""),
        ]
        for (pattern, replacement) in rules {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^[\s,.;:]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #",([.!?])"#, with: "$1", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)
        if let first = s.first, first.isLowercase, text.first?.isUppercase == true {
            s = first.uppercased() + s.dropFirst()
        }
        return s
    }
}
