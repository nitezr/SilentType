import Foundation

/// A language you can dictate in.
public struct DictationLanguage: Identifiable, Hashable, Sendable {
    /// BCP-47 identifier, such as "en-US" or "hi-IN".
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// The bare language code ("en", "hi").
    public var code: String { Languages.code(id) }
}

/// The languages SilentType offers, which voice models cover them, and which ones the lip model reads.
/// English is the default. You can pick up to two, then choose one per app, per AI prompt, or with a shortcut.
public enum Languages {
    public static let english = "en-US"
    /// How many languages you can pick.
    public static let maxChosen = 2

    public static let all: [DictationLanguage] = [
        DictationLanguage(id: "en-US", name: "English (US)"),
        DictationLanguage(id: "en-GB", name: "English (UK)"),
        DictationLanguage(id: "en-IN", name: "English (India)"),
        DictationLanguage(id: "hi-IN", name: "Hindi"),
        DictationLanguage(id: "es-ES", name: "Spanish"),
        DictationLanguage(id: "fr-FR", name: "French"),
        DictationLanguage(id: "de-DE", name: "German"),
        DictationLanguage(id: "it-IT", name: "Italian"),
        DictationLanguage(id: "pt-BR", name: "Portuguese"),
        DictationLanguage(id: "nl-NL", name: "Dutch"),
        DictationLanguage(id: "pl-PL", name: "Polish"),
        DictationLanguage(id: "ru-RU", name: "Russian"),
        DictationLanguage(id: "uk-UA", name: "Ukrainian"),
        DictationLanguage(id: "ja-JP", name: "Japanese"),
        DictationLanguage(id: "zh-CN", name: "Chinese (Mandarin)"),
        DictationLanguage(id: "ko-KR", name: "Korean"),
    ]

    public static func named(_ id: String) -> DictationLanguage? { all.first { $0.id == id } }
    public static func name(_ id: String) -> String { named(id)?.name ?? id }
    public static func code(_ id: String) -> String { String(id.prefix { $0 != "-" && $0 != "_" }).lowercased() }

    /// The language you picked, cleaned up: known languages only, no repeats, at most two, never empty.
    public static func normalised(_ ids: [String]) -> [String] {
        var out: [String] = []
        for id in ids where named(id) != nil && !out.contains(id) { out.append(id) }
        return out.isEmpty ? [english] : Array(out.prefix(maxChosen))
    }

    /// Parses "en-US, hi-IN" (also accepts names like "Hindi"), for the command line and MCP.
    public static func parse(_ text: String) -> [String]? {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var ids: [String] = []
        for p in parts {
            guard let l = all.first(where: { $0.id.lowercased() == p.lowercased() || $0.name.lowercased() == p.lowercased() }) else { return nil }
            ids.append(l.id)
        }
        guard !ids.isEmpty, ids.count <= maxChosen, Set(ids).count == ids.count else { return nil }
        return ids
    }

    private static let european = Set(["en", "es", "fr", "de", "it", "pt", "nl", "pl", "ru", "uk", "sv", "da", "fi", "cs", "sk",
                                       "sl", "hr", "bg", "ro", "hu", "el", "et", "lv", "lt", "mt"])

    /// Language codes each voice model understands. Apple's speech is missing on purpose: macOS
    /// decides what it supports on each Mac, so SilentType asks it at run time.
    public static let voiceCoverage: [String: Set<String>] = [
        "parakeet-ultra": european,
        "parakeet-tdt-v3": european,
        "fluid-speech-pro": european,
        "parakeet-tdt-v2": ["en"],
        "fluid-speech-mini": ["en"],
        "parakeet-unified-en": ["en"],
        "nemotron-multilingual": ["en", "es", "fr", "it", "pt", "de", "zh", "ja"],
        "cohere-transcribe-nano": ["en", "fr", "de", "it", "es", "pt", "el", "nl", "pl", "zh", "ja", "ko", "vi", "ar"],
    ]

    /// True or false when known; nil when macOS decides (Apple's speech).
    public static func voiceModel(_ model: String, covers language: String) -> Bool? {
        voiceCoverage[model].map { $0.contains(code(language)) }
    }

    /// The lip model reads English only for now. Clips in other languages are still saved,
    /// tagged with their language, so a lip model for that language can learn from them later.
    public static let lipCodes: Set<String> = ["en"]
    public static func lipsRead(_ language: String) -> Bool { lipCodes.contains(code(language)) }

    /// A short note for the AI cleanup step, so it keeps the text in the language that was spoken.
    public static func cleanupNote(_ language: String?) -> String? {
        guard let language, code(language) != "en" else { return nil }
        let n = name(language)
        return "The person dictated in \(n). Keep the text in \(n), written in its usual script. Never translate it. English words they used stay as they are."
    }
}
