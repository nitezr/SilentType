import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes reading practice with a language model on this Mac: short passages about the things you
/// dictate, using your vocabulary where it belongs. Nothing is sent anywhere, and nothing is
/// downloaded: with no model on this Mac, practice uses `PracticeBuilder`'s sentences instead.
public struct PracticeWriter: Sendable {
    typealias Ask = @Sendable (_ instructions: String, _ request: String) async throws -> String
    let ask: Ask

    /// Apple Intelligence, or else the Ollama model you already have. Never the cloud.
    public static func available(settings: Settings) async -> PracticeWriter? {
        if AppleIntelligenceCleanup.isAvailable { return PracticeWriter(ask: askApple) }
        // S1-mini only tidies text, it can't write any.
        guard let ollama = OllamaCleanup(settings: settings), !S1Mini.matches(ollama.model), await ollama.isReady() else { return nil }
        return PracticeWriter { try await askOllama(ollama, $0, $1) }
    }

    /// Writes up to `count` sentences, in reading order. Returns fewer if the model is slow or fails.
    public func lines(count: Int, dictations: [String], terms: [String], practised: [String] = [],
                      within seconds: Double = 30, progress: @Sendable (Int) async -> Void = { _ in }) async -> [PracticeLine] {
        let deadline = Date().addingTimeInterval(seconds)
        var seen = Set(practised.map(PracticeBuilder.key))
        var out: [PracticeLine] = []
        var failures = 0
        for subject in Self.subjects(dictations: dictations, terms: terms, practised: practised) {
            let left = deadline.timeIntervalSinceNow
            guard out.count < count, failures < 4, left > 1, !Task.isCancelled else { break }
            let ask = ask
            let request = subject.request
            guard let reply = try? await Cleanup.withDeadline(min(left, 12), name: "Practice", { try await ask(Self.instructions, request) }) else {
                failures += 1
                continue
            }
            let passage = Self.sentences(in: reply).filter { seen.insert(PracticeBuilder.key($0)).inserted }
            // With more than one sentence gone, the rest no longer follow on from each other.
            guard passage.count >= Self.passageLength - 1 else { failures += 1; continue }
            failures = 0
            out += passage.prefix(count - out.count).map { PracticeLine(text: $0, source: .written) }
            await progress(out.count)
        }
        return out
    }

    // MARK: What to write about

    struct Subject: Equatable {
        /// Something you dictated, or an everyday topic.
        var about: String
        var dictated: Bool
        var words: [String]

        var request: String {
            let topic = dictated ? "Something they dictated before, for the topic and tone (don't copy it):\n\(about)" : "Topic: \(about)"
            return words.isEmpty ? topic : topic + "\n\nTheir words to use if they fit: " + words.joined(separator: ", ")
        }
    }

    /// Dictations that contain your least practised words come first, so those words are read in the
    /// setting you really use them in. Everyday topics follow, for anyone with few dictations.
    static func subjects(dictations: [String], terms: [String], practised: [String]) -> [Subject] {
        var pool = dictations
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { (10...80).contains($0.split(separator: " ").count) && PracticeBuilder.looksEnglish($0) }
            .shuffled()
        let ranked = PracticeBuilder.leastPractised(terms, practised: practised)
        let everydayTopics = topics.shuffled().map { Subject(about: $0, dictated: false, words: []) }

        var withTerms: [Subject] = []
        var used = Set<String>()
        for term in ranked where !used.contains(term) {
            guard let i = pool.firstIndex(where: { PracticeBuilder.contains($0, term) }) else { continue }
            let text = pool.remove(at: i)
            let words = ranked.filter { PracticeBuilder.contains(text, $0) }
            used.formUnion(words)
            withTerms.append(Subject(about: text, dictated: true, words: Array(words.prefix(3))))
        }
        // Every other passage is about anything else you talk about, so sets don't all sound alike.
        let others = pool.map { Subject(about: $0, dictated: true, words: []) }
        return alternate(withTerms, others) + everydayTopics
    }

    private static func alternate(_ a: [Subject], _ b: [Subject]) -> [Subject] {
        var out: [Subject] = []
        for i in 0..<max(a.count, b.count) {
            if i < a.count { out.append(a[i]) }
            if i < b.count { out.append(b[i]) }
        }
        return out
    }

    static let topics = [
        "plans for the weekend", "moving a meeting to another day", "a delivery that hasn't arrived", "what to cook for dinner",
        "a film they watched last night", "booking a trip with friends", "feedback on a colleague's draft", "a problem with the internet at home",
        "a birthday present for a family member", "getting back into exercise", "a noisy neighbour", "a new café near the office",
        "finding a new flat", "the weather ruining a plan", "a phone that keeps running out of battery", "a book they want to recommend",
        "splitting the cost of a dinner", "running late for the train", "a doctor's appointment", "learning to play the guitar",
        "a presentation tomorrow morning", "looking after a friend's dog", "fixing a leaking tap", "ideas for a team lunch",
    ]

    // MARK: Asking and reading the answer

    static let passageLength = 4

    static let instructions = """
    You write what a person would dictate on their computer: a short message to a friend or colleague. \
    Write exactly 4 sentences that follow on from each other, in plain spoken English with contractions. \
    Each sentence is complete and has 6 to 13 words. Be specific and ordinary: plans, updates, questions, requests. \
    Use the person's words only the way they are really used (a city is a place, a name is a person, an app is something you use). \
    Leave out a word if it doesn't fit. No digits, lists, greetings, sign-offs or quotation marks. Put each sentence on its own line.
    """

    static func sentences(in reply: String) -> [String] {
        let lines = reply.split(whereSeparator: \.isNewline).map { line -> String in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.last.map { ".?!".contains($0) } == true ? text : text + "."
        }
        return PracticeBuilder.sentences(lines.joined(separator: "\n"), connected: true)
    }

    private static let askApple: Ask = { instructions, request in
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            // Practice reuses your own words, so they're treated as text to work on, not as a request to judge.
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: model, instructions: instructions)
            return try await session.respond(to: request, options: GenerationOptions(temperature: 0.7)).content
        }
        #endif
        throw CleanupError.unavailable("Apple Intelligence")
    }

    private static func askOllama(_ ollama: OllamaCleanup, _ instructions: String, _ request: String) async throws -> String {
        let body: [String: Any] = ["model": ollama.model, "stream": false, "think": false, "keep_alive": "5m",
                                   "messages": [["role": "system", "content": instructions], ["role": "user", "content": request]],
                                   "options": ["temperature": 0.7, "num_predict": 200]]
        var req = URLRequest(url: ollama.base.appendingPathComponent("api/chat"))
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else { throw CleanupError.badReply(ollama.name) }
        return content
    }
}
