import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What a cleanup engine gets: the lip reader's guesses (best first) and your words.
public struct CleanupRequest: Sendable {
    public var guesses: [String]
    public var words: [String]
    public var appName: String?

    public init(guesses: [String], words: [String], appName: String? = nil) {
        self.guesses = guesses
        self.words = words
        self.appName = appName
    }
}

public protocol CleanupService: Sendable {
    var name: String { get }
    func clean(_ request: CleanupRequest) async throws -> String
}

/// The instructions every language-model engine gets.
public enum CleanupPrompt {
    public static let system = """
    You repair text from a silent lip-reading keyboard. The person mouthed one sentence with no \
    sound; a lip reader produced the guesses below, best first. Lip reading mixes up sounds that \
    share a mouth shape: p/b/m, f/v, t/d/n, k/g, s/z, ch/j/sh, and it drops short words. Work out \
    the sentence the person most likely meant, using the guesses and the person's own words. \
    Reply with that one sentence only, with normal capitals and punctuation. No quotes, no notes.
    """

    static let examples: [(String, String)] = [
        ("1. tend me the neck before the beeting\n2. send me the deck before the meeting", "Send me the deck before the meeting."),
        ("1. bush the chances to get hub\n2. push the changes to get up", "Push the changes to GitHub."),
    ]

    public static func user(_ r: CleanupRequest) -> String {
        var s = "Guesses:\n" + r.guesses.prefix(5).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        if !r.words.isEmpty { s += "\n\nThe person's words: " + r.words.prefix(200).joined(separator: ", ") }
        if let app = r.appName { s += "\n\nTyping into: \(app)" }
        return s
    }

    /// Removes quotes, labels or a trailing explanation that small models sometimes add.
    public static func tidy(_ reply: String) -> String {
        var s = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let line = s.split(whereSeparator: \.isNewline).first { s = String(line) }
        for prefix in ["Sentence:", "Answer:", "Corrected:", "Output:"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if s.count >= 2, let f = s.first, let l = s.last, "\"“'".contains(f), "\"”'".contains(l) {
            s = String(s.dropFirst().dropLast())
        }
        return s
    }
}

// MARK: - Basic rules (no model)

public struct RulesCleanup: CleanupService {
    public let name = "Basic rules"
    public init() {}

    public func clean(_ request: CleanupRequest) async throws -> String { Self.format(request.guesses.first ?? "") }

    public static func format(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = s.first else { return "" }
        s = first.uppercased() + s.dropFirst()
        s = s.replacingOccurrences(of: #"\bi\b"#, with: "I", options: .regularExpression)
        if let last = s.last, !".?!".contains(last) {
            let questions = ["what", "why", "how", "when", "where", "who", "can", "could", "would", "should",
                             "is", "are", "do", "does", "did", "will"]
            let firstWord = s.split(separator: " ").first.map { $0.lowercased() } ?? ""
            s += questions.contains(firstWord) ? "?" : "."
        }
        return s
    }
}

// MARK: - Ollama

public struct OllamaCleanup: CleanupService {
    public let name: String
    let model: String
    let base: URL

    public init(model: String, url: String) {
        self.model = model
        self.base = URL(string: url) ?? URL(string: "http://127.0.0.1:11434")!
        name = "Ollama · \(model)"
    }

    /// True when Ollama answers and has the model.
    public func isReady() async -> Bool {
        var req = URLRequest(url: base.appendingPathComponent("api/tags"))
        req.timeoutInterval = 1.5
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else { return false }
        return models.contains { ($0["name"] as? String) == model || ($0["model"] as? String) == model }
    }

    public func clean(_ request: CleanupRequest) async throws -> String {
        var messages: [[String: String]] = [["role": "system", "content": CleanupPrompt.system]]
        for (q, a) in CleanupPrompt.examples {
            messages.append(["role": "user", "content": "Guesses:\n" + q])
            messages.append(["role": "assistant", "content": a])
        }
        messages.append(["role": "user", "content": CleanupPrompt.user(request)])
        let body: [String: Any] = ["model": model, "messages": messages, "stream": false, "think": false,
                                   "keep_alive": "30m", "options": ["temperature": 0, "num_predict": 120]]
        var req = URLRequest(url: base.appendingPathComponent("api/chat"))
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else { throw CleanupError.badReply(name) }
        return CleanupPrompt.tidy(content)
    }
}

// MARK: - Claude

public struct ClaudeCleanup: CleanupService {
    public static let model = "claude-haiku-5-5"
    public let name = "Claude Haiku 5.5"
    let apiKey: String

    public init(apiKey: String) { self.apiKey = apiKey }

    public func clean(_ request: CleanupRequest) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: Self.body(for: request))
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CleanupError.badReply(name) }
        return try Self.text(from: data)
    }

    static func body(for request: CleanupRequest) -> [String: Any] {
        var messages: [[String: Any]] = []
        for (q, a) in CleanupPrompt.examples {
            messages.append(["role": "user", "content": "Guesses:\n" + q])
            messages.append(["role": "assistant", "content": a])
        }
        messages.append(["role": "user", "content": CleanupPrompt.user(request)])
        return ["model": model, "max_tokens": 1024, "system": CleanupPrompt.system, "messages": messages,
                "output_config": ["effort": "low"]]
    }

    static func text(from data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CleanupError.badReply("Claude")
        }
        if json["stop_reason"] as? String == "refusal" { throw CleanupError.badReply("Claude") }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw CleanupError.badReply("Claude") }
        return CleanupPrompt.tidy(text)
    }
}

// MARK: - Apple Intelligence

public struct AppleIntelligenceCleanup: CleanupService {
    public let name = "Apple Intelligence"
    public init() {}

    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    public func clean(_ request: CleanupRequest) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let examples = CleanupPrompt.examples.map { "Guesses:\n\($0.0)\nSentence: \($0.1)" }.joined(separator: "\n\n")
            let session = LanguageModelSession(instructions: CleanupPrompt.system + "\n\nExamples:\n\n" + examples)
            let reply = try await session.respond(to: CleanupPrompt.user(request) + "\nSentence:",
                                                  options: GenerationOptions(temperature: 0))
            return CleanupPrompt.tidy(reply.content)
        }
        #endif
        throw CleanupError.unavailable(name)
    }
}

public enum CleanupError: LocalizedError {
    case unavailable(String)
    case badReply(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let n): return "\(n) isn't available on this Mac."
        case .badReply(let n): return "\(n) didn't return a sentence."
        }
    }
}

/// Picks the engine from settings, and falls back to basic rules if it fails.
public enum Cleanup {
    public static func run(_ request: CleanupRequest, settings: Settings, claudeKey: String?) async -> (text: String, engine: String) {
        for engine in await chain(settings: settings, claudeKey: claudeKey) {
            if let text = try? await engine.clean(request), !text.isEmpty { return (text, engine.name) }
        }
        let rules = RulesCleanup()
        return (RulesCleanup.format(request.guesses.first ?? ""), rules.name)
    }

    static func chain(settings: Settings, claudeKey: String?) async -> [CleanupService] {
        let ollama = OllamaCleanup(model: settings.ollamaModel, url: settings.ollamaURL)
        switch settings.cleanup {
        case .off: return []
        case .appleIntelligence: return [AppleIntelligenceCleanup()]
        case .ollama: return [ollama]
        case .claude: return claudeKey.map { [ClaudeCleanup(apiKey: $0)] } ?? []
        case .automatic:
            // Ollama first: in our tests it fixed far more lip-reading mistakes than Apple's model.
            var engines: [CleanupService] = []
            if await ollama.isReady() { engines.append(ollama) }
            if AppleIntelligenceCleanup.isAvailable { engines.append(AppleIntelligenceCleanup()) }
            if let key = claudeKey { engines.append(ClaudeCleanup(apiKey: key)) }
            return engines
        }
    }
}
