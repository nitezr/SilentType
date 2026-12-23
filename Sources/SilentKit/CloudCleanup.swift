import Foundation

/// Optional cloud cleanup with the user's own key. Only the recognised text, your prompt
/// and your vocabulary go out, never audio, video or anything read from your screen, and only when the user picks one of these engines.

public struct OpenAICleanup: CleanupService {
    public let name: String
    let model: String
    let key: String

    public init?(settings: Settings) {
        guard let key = Keychain.get(Keychain.openAI) else { return nil }
        self.key = key
        model = settings.openAIModel
        name = "OpenAI · \(settings.openAIModel)"
    }

    public func clean(_ request: CleanupRequest) async throws -> String {
        let request = request.withoutScreen
        var messages: [[String: String]] = [["role": "system", "content": CleanupPrompt.system(request)]]
        for (q, a) in CleanupPrompt.examples(request.source) {
            messages.append(["role": "user", "content": q])
            messages.append(["role": "assistant", "content": a])
        }
        messages.append(["role": "user", "content": CleanupPrompt.user(request)])
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "messages": messages])
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any],
              let content = message["content"] as? String else { throw CleanupError.badReply(name) }
        return CleanupPrompt.tidy(content)
    }
}

public struct AnthropicCleanup: CleanupService {
    public let name: String
    let model: String
    let key: String

    public init?(settings: Settings) {
        guard let key = Keychain.get(Keychain.anthropic) else { return nil }
        self.key = key
        model = settings.anthropicModel
        name = "Anthropic · \(settings.anthropicModel)"
    }

    public func clean(_ request: CleanupRequest) async throws -> String {
        let request = request.withoutScreen
        var messages: [[String: String]] = []
        for (q, a) in CleanupPrompt.examples(request.source) {
            messages.append(["role": "user", "content": q])
            messages.append(["role": "assistant", "content": a])
        }
        messages.append(["role": "user", "content": CleanupPrompt.user(request)])
        let body: [String: Any] = ["model": model, "max_tokens": 1024, "system": CleanupPrompt.system(request),
                                   "messages": messages, "output_config": ["effort": "low"]]
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["stop_reason"] as? String) != "refusal",
              let blocks = json["content"] as? [[String: Any]] else { throw CleanupError.badReply(name) }
        let text = blocks.filter { ($0["type"] as? String) == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw CleanupError.badReply(name) }
        return CleanupPrompt.tidy(text)
    }
}

extension OllamaCleanup {
    /// Models already installed in Ollama on this Mac. SilentType never downloads one itself.
    public static func installedModels(settings: Settings) async -> [String] {
        guard let base = settings.localOllamaURL.flatMap(URL.init(string:)) else { return [] }
        var req = URLRequest(url: base.appendingPathComponent("api/tags"))
        req.timeoutInterval = 1.5
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { $0["name"] as? String }.sorted()
    }
}
