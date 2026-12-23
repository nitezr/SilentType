import Foundation
import NaturalLanguage

/// One sentence to read aloud. The text shown is also the label of the clip it produces.
public struct PracticeLine: Equatable, Sendable, Identifiable {
    public enum Source: String, Sendable { case written, dictation, everyday }
    public var text: String
    public var source: Source
    public var id: String { text }

    public init(text: String, source: Source) {
        self.text = text
        self.source = source
    }
}

/// Puts a practice set together on this Mac. Passages written by `PracticeWriter` come first. Without
/// them, a set is made of whole sentences you've dictated and built-in everyday ones.
///
/// Text the lip model can't be taught from (digits, links, code, other languages) is left out.
public enum PracticeBuilder {
    static let words = 4...16

    /// - Parameters:
    ///   - written: passages from `PracticeWriter`, kept in order.
    ///   - dictations: things you've said, any order.
    ///   - terms: your vocabulary. Sentences you dictated that use it are preferred.
    ///   - practised: sentences you've already read, so new ones come first.
    public static func lines(count: Int, written: [PracticeLine] = [], dictations: [String], terms: [String],
                             practised: [String] = []) -> [PracticeLine] {
        guard count > 0 else { return [] }
        var timesRead: [String: Int] = [:]
        for p in practised { timesRead[key(p), default: 0] += 1 }

        var used = Set<String>()
        var out = Array(written.filter { used.insert(key($0.text)).inserted }.prefix(count))
        guard out.count < count else { return out }
        func add(_ texts: [String], _ source: PracticeLine.Source, upTo total: Int) {
            for t in texts {
                guard out.count < total else { return }
                if used.insert(key(t)).inserted { out.append(PracticeLine(text: t, source: source)) }
            }
        }

        var found = Set<String>()
        let mine = dictations.flatMap { sentences($0) }.filter { found.insert(key($0)).inserted }
        let fresh = ranked(mine.filter { timesRead[key($0)] == nil }, terms: terms, practised: practised)
        // Dictated sentences can hold slips, so they're at most half while there are others to read.
        if written.isEmpty { add(fresh, .dictation, upTo: count / 2) }
        add(everyday.filter { timesRead[key($0)] == nil }, .everyday, upTo: count)
        add(fresh, .dictation, upTo: count)
        // Everything has been read: start again with what was read least.
        let again = (everyday.map { PracticeLine(text: $0, source: .everyday) } + mine.map { PracticeLine(text: $0, source: .dictation) })
            .enumerated()
            .sorted { (timesRead[key($0.element.text)] ?? 0, $0.offset) < (timesRead[key($1.element.text)] ?? 0, $1.offset) }
        for (_, line) in again { add([line.text], line.source, upTo: count) }
        return written.isEmpty ? spread(out) : out
    }

    // MARK: Sentences from dictations

    /// The whole sentences in a text that are the right length to read. Nothing is cut out of a
    /// longer one: half a sentence is hard to read naturally.
    /// - Parameter connected: the sentences will be read one after the other, so they may lean on each other.
    static func sentences(_ text: String, connected: Bool = false) -> [String] {
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'")
        var pieces: [String] = []
        for line in plain.split(whereSeparator: \.isNewline) {
            var current: [Substring] = []
            for token in line.split(whereSeparator: \.isWhitespace) {
                current.append(token)
                if let end = token.last, ".?!".contains(end) {
                    pieces.append(current.joined(separator: " "))
                    current = []
                }
            }
            // What's left has no full stop, so it broke off.
        }
        return pieces.compactMap(tidy).filter { suitable($0) && (connected || standsAlone($0)) }
    }

    /// Starting with a joining word means it leans on the sentence before.
    private static func standsAlone(_ s: String) -> Bool {
        let leaning: Set<String> = ["and", "but", "so", "because", "or", "then", "which", "also", "like"]
        return !leaning.contains(Learning.words(s).first ?? "")
    }

    private static func tidy(_ s: String) -> String? {
        let trimmed = s.trimmingCharacters(in: CharacterSet(charactersIn: " -*\u{2022}\u{2013}\u{2014},;:\"\u{201C}\u{201D}()"))
        guard let first = trimmed.first else { return nil }
        let text = first.uppercased() + trimmed.dropFirst()
        return ".?!".contains(text.last!) ? text : text + "."
    }

    static func suitable(_ s: String) -> Bool {
        let tokens = s.split(separator: " ")
        guard words.contains(tokens.count) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ ',.?!-:;\"\u{201C}\u{201D}()")
        guard s.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        // A dot inside a word is a link, a file name or code.
        guard !tokens.contains(where: { $0.dropLast().contains(".") }) else { return false }
        // The same few words over and over is a transcription slip, not a sentence.
        let spoken = Learning.words(s)
        guard Set(spoken).count * 2 > spoken.count, !zip(spoken, spoken.dropFirst()).contains(where: ==) else { return false }
        return looksEnglish(s)
    }

    /// The lip model reads English only, and speech in another language leaves odd transcripts.
    static func looksEnglish(_ s: String) -> Bool {
        let recogniser = NLLanguageRecognizer()
        recogniser.processString(s)
        return (recogniser.languageHypotheses(withMaximum: 3)[.english] ?? 0) >= 0.5
    }

    /// Picks sentences one at a time, each adding the most of your common words not covered yet.
    static func pick(_ count: Int, from pool: [String], frequency: [String: Int]) -> [String] {
        var left = pool.map { (text: $0, words: Array(Set(Learning.words($0))).sorted()) }
        var covered: [String: Int] = [:]
        var out: [String] = []
        while out.count < count, !left.isEmpty {
            func value(_ words: [String]) -> Double {
                let gain = words.reduce(0.0) { sum, w in
                    sum + log(1 + Double(frequency[w] ?? 1)) / Double(1 + 2 * (covered[w] ?? 0))
                }
                return gain / Double(words.count).squareRoot()
            }
            let scores = left.map { value($0.words) }
            let best = scores.indices.max { scores[$0] < scores[$1] }!
            let chosen = left.remove(at: best)
            for w in chosen.words { covered[w, default: 0] += 1 }
            out.append(chosen.text)
        }
        return out
    }

    // MARK: Vocabulary

    /// The sentences with your least practised words first, then the ones that cover the most of the
    /// words you use often.
    private static func ranked(_ pool: [String], terms: [String], practised: [String]) -> [String] {
        var left = pool, first: [String] = []
        for term in leastPractised(terms, practised: practised) {
            if first.contains(where: { contains($0, term) }) { continue }
            if let i = left.firstIndex(where: { contains($0, term) }) { first.append(left.remove(at: i)) }
        }
        var frequency: [String: Int] = [:]
        for s in pool { for w in Set(Learning.words(s)) { frequency[w, default: 0] += 1 } }
        return first + pick(60, from: left, frequency: frequency)
    }

    /// Terms the lip model can learn (English letters, up to three words), least read first.
    static func leastPractised(_ terms: [String], practised: [String]) -> [String] {
        let letters = CharacterSet.letters.union(CharacterSet(charactersIn: " '-"))
        var seen = Set<String>()
        return terms.filter { t in
            t.count >= 2 && t.unicodeScalars.allSatisfy { $0.isASCII && letters.contains($0) }
                && t.split(separator: " ").count <= 3 && seen.insert(t.lowercased()).inserted
        }
        .enumerated()
        .map { term in (term: term.element, order: term.offset, times: practised.filter { contains($0, term.element) }.count) }
        .sorted { ($0.times, $0.order) < ($1.times, $1.order) }
        .map(\.term)
    }

    /// Whether a text uses a term as whole words.
    static func contains(_ text: String, _ term: String) -> Bool {
        (" " + key(text) + " ").contains(" " + key(term) + " ")
    }

    // MARK: Helpers

    /// Compares sentences by their words only.
    public static func key(_ s: String) -> String { Learning.words(s).joined(separator: " ") }

    /// Alternates dictated and everyday sentences.
    private static func spread(_ lines: [PracticeLine]) -> [PracticeLine] {
        let a = lines.filter { $0.source == .dictation }, b = lines.filter { $0.source != .dictation }
        var out: [PracticeLine] = []
        for i in 0..<max(a.count, b.count) {
            if i < a.count { out.append(a[i]) }
            if i < b.count { out.append(b[i]) }
        }
        return out
    }

    /// For anyone's first practice, before there are enough dictations to draw from. At least 60, so
    /// the longest set works on day one.
    static let everyday = [
        "Can we move the meeting to later this afternoon?",
        "I'll send you the file before the end of the day.",
        "Thanks for getting back to me so quickly.",
        "Could you please give me a call when you're free?",
        "I think we should keep it simple for now.",
        "What time are you planning to leave tomorrow?",
        "Let me know if anything changes on your side.",
        "The first version looks good, but the colours feel wrong.",
        "We're running about five minutes late, sorry about that.",
        "Please remind me to buy milk and bread on the way home.",
        "Everything is working well after the latest update.",
        "Do you want to grab lunch somewhere near the office?",
        "I haven't had a chance to look at it yet.",
        "Maybe we can find a better way to explain this.",
        "Which one of these do you like the most?",
        "She told me the package should arrive on Friday.",
        "It would be great to have your feedback by Monday.",
        "I'm not sure why the page keeps loading so slowly.",
        "Let's finish this first and then talk about the rest.",
        "Would you mind sharing the link with everyone?",
        "My phone battery is almost dead, so I'll write later.",
        "The weather was much better than we expected.",
        "How much would it cost to change both of them?",
        "Please make the button bigger and move it to the top.",
        "I agree with you, that's probably the right choice.",
        "They haven't replied to my message from yesterday.",
        "Just follow the same steps we used last week.",
        "Happy birthday, I hope you have a wonderful day.",
        "There's a small problem with the second part of the plan.",
        "Give me a moment while I check my calendar.",
        "Can you open the window, it's getting warm in here?",
        "We should book the tickets before the prices go up.",
        "I left my keys on the table next to the door.",
        "The children are playing football in the park.",
        "Tell him we'll be there in about half an hour.",
        "Is there a good place for coffee around the corner?",
        "I've read the first chapter and I really like it.",
        "Please keep your voice down, the baby is asleep.",
        "The train was full, so we had to stand the whole way.",
        "What did you think of the film we watched last night?",
        "Put the vegetables in the pan and stir them slowly.",
        "My brother moved to a bigger flat last month.",
        "Could you check whether the shop is still open?",
        "We need fresh paper and a few blue pens.",
        "I usually go for a walk before breakfast.",
        "That was the funniest story I've heard all week.",
        "Leave the box by the front gate, please.",
        "He forgot his jacket, but it wasn't very cold.",
        "Shall we try the new place across the road?",
        "The doctor said I should drink more water.",
        "Bring a warm blanket and something to eat.",
        "Who is going to pick up the parcel from the post office?",
        "I'm looking forward to a quiet weekend at home.",
        "The music was so loud that we could barely talk.",
        "Save the photos before you clean up your phone.",
        "You can park behind the building for free.",
        "It started to rain just as we left the house.",
        "Would you rather have tea or orange juice?",
        "We finished the job much faster than last time.",
        "Their garden is full of yellow and purple flowers.",
        "Don't forget to switch off the lights when you go.",
        "I'd love to visit the mountains in spring.",
        "The bus stops right in front of the library.",
        "Ask her if she wants to join us for dinner.",
        "This chair is more comfortable than it looks.",
    ]
}
