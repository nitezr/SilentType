import Foundation
import NaturalLanguage

/// One sentence to read aloud. The text shown is also the label of the clip it produces.
public struct PracticeLine: Equatable, Sendable, Identifiable {
    public enum Source: String, Sendable { case dictation, vocabulary, everyday }
    public var text: String
    public var source: Source
    public var id: String { text }

    public init(text: String, source: Source) {
        self.text = text
        self.source = source
    }
}

/// Builds reading practice from what you've dictated and your vocabulary, on this Mac.
///
/// Sentences are kept short enough to read in a few seconds, and are picked so that together they
/// cover as many of the words you use most as possible. Text the lip model can't be taught from
/// (digits, links, code, other languages) is left out.
public enum PracticeBuilder {
    static let words = 4...16

    /// - Parameters:
    ///   - dictations: things you've said, any order.
    ///   - terms: your vocabulary.
    ///   - practised: sentences you've already read, so new ones come first.
    public static func lines(count: Int, dictations: [String], terms: [String], practised: [String] = []) -> [PracticeLine] {
        guard count > 0 else { return [] }
        var timesRead: [String: Int] = [:]
        for p in practised { timesRead[key(p), default: 0] += 1 }

        var seen = Set<String>()
        let mine = dictations.flatMap(sentences).filter { seen.insert(key($0)).inserted }
        var frequency: [String: Int] = [:]
        for s in mine { for w in Set(Learning.words(s)) { frequency[w, default: 0] += 1 } }

        // About a third of a set covers your names and jargon, least practised first.
        let vocabulary = vocabularyLines(limit: count / 3, terms: terms, practised: practised)
            .filter { seen.insert(key($0)).inserted }

        let fresh = mine.filter { timesRead[key($0)] == nil }
        var said = pick(count - vocabulary.count, from: fresh, frequency: frequency)
            .map { PracticeLine(text: $0, source: .dictation) }

        // Too few dictations yet: fill up with everyday sentences, then with ones you've read before.
        var missing = count - vocabulary.count - said.count
        if missing > 0 {
            let more = everyday.filter { timesRead[key($0)] == nil && seen.insert(key($0)).inserted }.prefix(missing)
            said += more.map { PracticeLine(text: $0, source: .everyday) }
            missing -= more.count
        }
        if missing > 0 {
            let again = mine.map { PracticeLine(text: $0, source: .dictation) } + everyday.map { PracticeLine(text: $0, source: .everyday) }
            var used = Set((said.map(\.text) + vocabulary).map(key))
            said += again.filter { timesRead[key($0.text)] != nil && used.insert(key($0.text)).inserted }
                .enumerated()
                .sorted { (timesRead[key($0.element.text)]!, $0.offset) < (timesRead[key($1.element.text)]!, $1.offset) }
                .prefix(missing).map(\.element)
        }
        return mix(said, vocabulary.map { PracticeLine(text: $0, source: .vocabulary) })
    }

    // MARK: Sentences from dictations

    /// Splits text into readable sentences and drops anything unsuitable.
    static func sentences(_ text: String) -> [String] {
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'")
        var pieces: [String] = []
        for line in plain.split(whereSeparator: \.isNewline) {
            var current: [Substring] = []
            for token in line.split(whereSeparator: \.isWhitespace) {
                current.append(token)
                if let end = token.last, ".?!".contains(end) {
                    pieces += fit(current)
                    current = []
                }
            }
            pieces += fit(current)
        }
        return pieces.compactMap(tidy).filter(suitable)
    }

    /// Cuts a long sentence into parts of at most 16 words, at a comma or joining word if possible.
    private static func fit(_ tokens: [Substring]) -> [String] {
        guard tokens.count > words.upperBound else { return tokens.isEmpty ? [] : [tokens.joined(separator: " ")] }
        let joining: Set<String> = ["and", "but", "so", "because", "or", "then", "which", "if", "when"]
        let range = words.lowerBound...min(words.upperBound, tokens.count - words.lowerBound)
        let cut = range.last { tokens[$0 - 1].last.map { ",;:".contains($0) } == true }
            ?? range.last { joining.contains(tokens[$0].lowercased()) }
            ?? range.upperBound
        return [tokens[..<cut].joined(separator: " ")] + fit(Array(tokens[cut...]))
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
    private static func looksEnglish(_ s: String) -> Bool {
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

    // MARK: Sentences for vocabulary

    private static let carriers = [
        "Can you check %@ and tell me what you think?",
        "I was talking about %@ this morning.",
        "Let's go over %@ again tomorrow.",
        "Please add %@ to the notes.",
        "We should start with %@ next time.",
        "Did you hear anything new about %@ today?",
    ]
    private static let pairCarriers = [
        "I need to talk about %@ and %@ this week.",
        "Please put %@ next to %@ on the list.",
        "First we look at %@, and then at %@.",
        "Is it about %@ or %@ this time?",
    ]

    static func vocabularyLines(limit: Int, terms: [String], practised: [String]) -> [String] {
        let letters = CharacterSet.letters.union(CharacterSet(charactersIn: " '-"))
        var seen = Set<String>()
        let usable = terms.filter { t in
            t.count >= 2 && t.unicodeScalars.allSatisfy { $0.isASCII && letters.contains($0) }
                && t.split(separator: " ").count <= 3 && seen.insert(t.lowercased()).inserted
        }
        guard limit > 0, !usable.isEmpty else { return [] }
        let read = practised.map { " " + key($0) + " " }
        let ranked = usable.enumerated()
            .map { (term: $0.element, order: $0.offset, times: read.filter { [k = " " + key($0.element) + " "] in $0.contains(k) }.count) }
            .sorted { ($0.times, $0.order) < ($1.times, $1.order) }

        // With more words than sentences, two go in each sentence so more of them get read.
        let paired = ranked.count > limit
        var out: [String] = []
        var i = 0
        while out.count < limit, i < ranked.count {
            let a = ranked[i]
            let turn = a.times + out.count
            if paired, i + 1 < ranked.count {
                out.append(String(format: pairCarriers[turn % pairCarriers.count], a.term, ranked[i + 1].term))
                i += 2
            } else {
                out.append(String(format: carriers[turn % carriers.count], a.term))
                i += 1
            }
        }
        return out
    }

    // MARK: Helpers

    /// Compares sentences by their words only.
    public static func key(_ s: String) -> String { Learning.words(s).joined(separator: " ") }

    /// Spreads the vocabulary sentences evenly through the rest.
    private static func mix(_ a: [PracticeLine], _ b: [PracticeLine]) -> [PracticeLine] {
        guard !b.isEmpty else { return a }
        let step = max(1, a.count / b.count)
        var out: [PracticeLine] = [], rest = b[...]
        for (i, line) in a.enumerated() {
            out.append(line)
            if (i + 1) % step == 0, let next = rest.popFirst() { out.append(next) }
        }
        return out + rest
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
