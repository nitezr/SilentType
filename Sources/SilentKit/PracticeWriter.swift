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
                      within seconds: Double? = nil, progress: @Sendable (Int) async -> Void = { _ in }) async -> [PracticeLine] {
        // About twice what Apple Intelligence needs.
        let seconds = seconds ?? 15 + Double(count) / 2
        let deadline = Date().addingTimeInterval(seconds)
        let known = await sort(Self.unsaid(terms, dictations: dictations, practised: practised), within: min(seconds, 12))
        var seen = Set(practised.map(PracticeBuilder.key))
        var out: [PracticeLine] = []
        var failures = 0
        for subject in Self.subjects(dictations: dictations, terms: terms, practised: practised, known: known) {
            let left = deadline.timeIntervalSinceNow
            guard out.count < count, failures < 4, left > 1, !Task.isCancelled else { break }
            guard let reply = await answer(Self.instructions, subject.request, within: min(left, 12)) else {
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

    private func answer(_ instructions: String, _ request: String, within seconds: Double) async -> String? {
        let ask = ask
        return try? await Cleanup.withDeadline(seconds, name: "Practice") { try await ask(instructions, request) }
    }

    // MARK: Vocabulary you haven't dictated yet

    /// Words whose meaning the model knows, so they can be used the way they really are. A word it
    /// isn't sure about is only read in the setting you dictated it in.
    struct Known: Equatable {
        var people: [String] = []
        var places: [String] = []
        var apps: [String] = []
    }

    func sort(_ terms: [String], within seconds: Double) async -> Known {
        guard !terms.isEmpty, let reply = await answer(Self.sorting, terms.joined(separator: "\n"), within: seconds) else { return Known() }
        return Self.known(in: reply, terms: terms)
    }

    static let sorting = """
    For each word, say what it is: person (a first name), place (a real city or region), app (a well-known app or website) or unsure. \
    Say unsure unless you know the word well. Answer with one line per word, like this:
    Maria = person
    Lisbon = place
    Spotify = app
    Zentrix = unsure
    """

    static func known(in reply: String, terms: [String]) -> Known {
        var known = Known()
        for line in reply.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let term = terms.first(where: { $0.lowercased() == parts[0].lowercased() }) else { continue }
            switch parts[1].lowercased() {
            case "person": known.people.append(term)
            case "place": known.places.append(term)
            case "app": known.apps.append(term)
            default: break
            }
        }
        return known
    }

    /// The least practised words that are in none of your dictations. Names only: they start with a capital.
    /// Your own name is left out, since you wouldn't talk about yourself by name.
    static func unsaid(_ terms: [String], dictations: [String], practised: [String], owner: String = NSFullUserName()) -> [String] {
        let said = dictations.joined(separator: " ")
        let name = Set(Learning.words(owner))
        // The Mac may only know your first name. A full name in your vocabulary gives the rest.
        let own = terms.map { Set(Learning.words($0)) }.filter { !name.isDisjoint(with: $0) }.reduce(name) { $0.union($1) }
        return Array(PracticeBuilder.leastPractised(terms, practised: practised)
            .filter { $0.first?.isUppercase == true && !PracticeBuilder.contains(said, $0) && own.isDisjoint(with: Learning.words($0)) }
            .prefix(40))
    }

    // MARK: What to write about

    struct Subject: Equatable {
        /// Something you dictated, or an everyday topic.
        var about: String
        var dictated: Bool
        /// Words from your vocabulary that belong here.
        var words: [String] = []
        var people: [String] = []
        var place: String?
        var app: String?

        var request: String {
            var parts = [dictated ? "Something they dictated before, for the topic and tone (don't copy it):\n\(about)" : "Topic: \(about)"]
            if !words.isEmpty { parts.append("Words from it to use: " + words.joined(separator: ", ")) }
            if !people.isEmpty { parts.append("People they know: " + people.joined(separator: ", ")) }
            if let place { parts.append("A place they know: " + place) }
            if let app { parts.append("An app they use: " + app) }
            return parts.joined(separator: "\n\n")
        }
    }

    /// Dictations that contain your least practised words, so those are read in the setting you use
    /// them in, take turns with everyday topics that fit the other names in your vocabulary.
    static func subjects(dictations: [String], terms: [String], practised: [String], known: Known = Known()) -> [Subject] {
        var pool = dictations
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { (10...80).contains($0.split(separator: " ").count) && PracticeBuilder.looksEnglish($0) }
            .shuffled()
        let ranked = PracticeBuilder.leastPractised(terms, practised: practised)
            // A phrase in small letters is usually a fix for a misheard word, not a name.
            .filter { !$0.contains(" ") || $0 != $0.lowercased() }

        var mine: [Subject] = []
        var used = Set<String>()
        for term in ranked where !used.contains(term) {
            guard let i = pool.firstIndex(where: { PracticeBuilder.contains($0, term) }) else { continue }
            let text = pool.remove(at: i)
            let words = ranked.filter { PracticeBuilder.contains(text, $0) }
            used.formUnion(words)
            mine.append(Subject(about: text, dictated: true, words: Array(words.prefix(3))))
        }
        mine += pool.map { Subject(about: $0, dictated: true) }

        var people = known.people[...], places = known.places[...], apps = known.apps[...]
        let everyday = zip(home.shuffled(), work.shuffled()).flatMap { [$0, $1] }.enumerated().map { i, topic in
            var s = Subject(about: topic, dictated: false)
            s.people = [people.popFirst(), people.popFirst()].compactMap { $0 }
            // Even ones are about home, odd ones about work.
            if i % 2 == 0 { s.place = places.popFirst() } else { s.app = apps.popFirst() }
            return s
        }
        return alternate(mine, everyday)
    }

    private static func alternate(_ a: [Subject], _ b: [Subject]) -> [Subject] {
        var out: [Subject] = []
        for i in 0..<max(a.count, b.count) {
            if i < a.count { out.append(a[i]) }
            if i < b.count { out.append(b[i]) }
        }
        return out
    }

    static let home = [
        "a weekend trip with friends", "visiting family next month", "a parcel that hasn't arrived", "cooking dinner for guests",
        "a film they watched last night", "a birthday present for a friend", "getting back into running", "a train that was cancelled",
        "looking for a new flat", "the weather ruining a plan", "a wedding they're invited to", "looking after a friend's dog",
    ]
    static let work = [
        "moving a meeting to another day", "feedback on a colleague's draft", "a presentation tomorrow morning", "a file that someone can't open",
        "notes from a call with a customer", "someone new joining the team", "a task that's taking longer than expected", "a mistake in last month's report",
        "asking a colleague to take over for a day", "a design they really like", "finding a time for an interview", "a small bug that a customer found",
    ]

    // MARK: Asking and reading the answer

    static let passageLength = 4

    static let instructions = """
    You write short messages that people read aloud. Each one is something a person would really say to a friend or colleague. \
    Write exactly 4 sentences that tell one small, specific story or request from start to finish. \
    Every sentence is complete and grammatical, never clipped like a note, in warm spoken English with contractions, 7 to 14 words long. \
    Name concrete things: who, what, when, why. \
    Use the words, people, place or app you're given, but only the way they are really used, and leave out any that don't belong. \
    Write times and numbers as words. No lists, greetings, sign-offs or quotation marks. Put each sentence on its own line.

    Example, about a broken heater:
    The heating in my flat stopped working again last night.
    I've called the landlord, and he's sending someone on Thursday morning.
    Could you let them in, since I'll be stuck at the office?
    I'll leave the spare key with Maria downstairs.

    Example, about a report:
    I read your report on the train this morning, and I really enjoyed it.
    The second chapter explains the problem better than anything we've written before.
    I'd only cut the last page, because it repeats the introduction.
    Do you want to go through it together after lunch?
    """

    static func sentences(in reply: String) -> [String] {
        let lines = reply.split(whereSeparator: \.isNewline).map { line -> String in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.last.map { ".?!".contains($0) } == true ? text : text + "."
        }
        return PracticeBuilder.sentences(lines.joined(separator: "\n"), connected: true).filter { !clipped.contains(Learning.words($0).first ?? "") }
    }

    /// A sentence that opens like this has lost its subject: "Got the file", "Need help with this".
    private static let clipped: Set<String> = ["got", "need", "needs", "wonder", "wondering", "hoping", "thinking", "updates"]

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
