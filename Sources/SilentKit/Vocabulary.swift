import Foundation

/// Your words (names, products, jargon) and fixes for things the lip reader keeps getting wrong.
public struct Vocabulary: Codable, Equatable, Sendable {
    public struct Replacement: Codable, Equatable, Hashable, Sendable {
        public var heard: String
        public var write: String
        public init(heard: String, write: String) {
            self.heard = heard
            self.write = write
        }
    }

    public var words: [String] = []
    public var replacements: [Replacement] = []

    public init(words: [String] = [], replacements: [Replacement] = []) {
        self.words = words
        self.replacements = replacements
    }

    public static func load() -> Vocabulary { Store.load(Vocabulary.self, from: Store.vocabularyFile) ?? Vocabulary() }
    public func save() throws { try Store.save(self, to: Store.vocabularyFile) }

    // MARK: Editing (shared by the app, the command line and MCP)

    /// Adds words, skipping blanks and ones already there (any capitalisation). Returns what was added.
    @discardableResult
    public mutating func add(words new: [String]) -> [String] {
        var known = Set(words.map { $0.lowercased() })
        var added: [String] = []
        for raw in new {
            let w = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty, known.insert(w.lowercased()).inserted else { continue }
            words.append(w)
            added.append(w)
        }
        return added
    }

    @discardableResult
    public mutating func remove(words gone: [String]) -> [String] {
        let drop = Set(gone.map { $0.lowercased().trimmingCharacters(in: .whitespaces) })
        let removed = words.filter { drop.contains($0.lowercased()) }
        words.removeAll { drop.contains($0.lowercased()) }
        return removed
    }

    /// Adds or updates fixes, matched on what was heard (any capitalisation).
    @discardableResult
    public mutating func add(replacements new: [Replacement]) -> Int {
        var count = 0
        for r in new {
            let heard = r.heard.trimmingCharacters(in: .whitespaces)
            let write = r.write.trimmingCharacters(in: .whitespaces)
            guard !heard.isEmpty, !write.isEmpty else { continue }
            replacements.removeAll { $0.heard.lowercased() == heard.lowercased() }
            replacements.append(Replacement(heard: heard, write: write))
            count += 1
        }
        return count
    }

    @discardableResult
    public mutating func remove(heard: [String]) -> Int {
        let drop = Set(heard.map { $0.lowercased() })
        let before = replacements.count
        replacements.removeAll { drop.contains($0.heard.lowercased()) }
        return before - replacements.count
    }

    /// Bulk import from text: one entry per line; "heard -> write" (or →, =>) lines become fixes,
    /// everything else a word. Lines starting with # are ignored. Returns (words, fixes) added.
    @discardableResult
    public mutating func importText(_ text: String) -> (words: Int, fixes: Int) {
        var newWords: [String] = []
        var newFixes: [Replacement] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.hasPrefix("#") { continue }
            if let arrow = ["->", "→", "=>"].lazy.compactMap({ s.range(of: $0) }).first {
                newFixes.append(Replacement(heard: String(s[..<arrow.lowerBound]), write: String(s[arrow.upperBound...])))
            } else {
                newWords.append(contentsOf: s.split(separator: ",").map(String.init))
            }
        }
        return (add(words: newWords).count, add(replacements: newFixes))
    }

    /// Your words plus the spellings your fixes produce: what the cleanup engines should prefer.
    public var allTerms: [String] {
        var seen = Set<String>()
        return (words + replacements.map(\.write)).filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: Applying

    /// Fixes first, then (for lip reading) look-alikes of your words, then your capitalisation.
    public func apply(to text: String, lips: Bool = false) -> String {
        var out = text
        for r in replacements.sorted(by: { $0.heard.count > $1.heard.count }) {
            out = Self.replaceWhole(r.heard, with: r.write, in: out)
        }
        if lips { out = LookAlike.correct(out, toward: words) }
        for w in words {
            out = Self.replaceWhole(w, with: w, in: out)
        }
        return out
    }

    /// Learns a fix from a correction when exactly one short phrase changed, e.g.
    /// "send it to pria" → "send it to Priya" adds `pria → Priya`. Returns true if a fix was added.
    @discardableResult
    public mutating func learn(from heard: String, corrected: String) -> Bool {
        func tokens(_ s: String) -> [String] { s.split(whereSeparator: { $0.isWhitespace }).map { String($0).trimmingCharacters(in: .punctuationCharacters) } }
        let a = tokens(heard), b = tokens(corrected)
        guard !a.isEmpty, !b.isEmpty else { return false }
        var start = 0
        while start < min(a.count, b.count), a[start].lowercased() == b[start].lowercased() { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA - 1].lowercased() == b[endB - 1].lowercased() { endA -= 1; endB -= 1 }
        let from = a[start..<endA].joined(separator: " "), to = b[start..<endB].joined(separator: " ")
        guard !from.isEmpty, !to.isEmpty, endA - start <= 3, endB - start <= 3, from.lowercased() != to.lowercased() else { return false }
        return add(replacements: [Replacement(heard: from.lowercased(), write: to)]) > 0
    }

    static func replaceWhole(_ target: String, with replacement: String, in text: String) -> String {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: target) + "(?![\\p{L}\\p{N}])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                           withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }
}

/// Words that look the same on the lips. Many sounds share a mouth shape (p/b/m, f/v, t/d/n, k/g,
/// s/z, ch/j/sh), so "get hub" and "GitHub" look identical to a lip reader.
public enum LookAlike {
    /// A word's lip-shape signature: consonants mapped to their mouth shape, vowels and repeats dropped.
    public static func signature(_ text: String) -> String {
        let s = Array(text.lowercased().filter(\.isLetter))
        var out: [Character] = []
        var i = 0
        while i < s.count {
            let c = s[i]
            let next: Character? = i + 1 < s.count ? s[i + 1] : nil
            var mapped: Character?
            if (c == "c" || c == "s") && next == "h" { mapped = "J"; i += 1 }
            else if c == "t" && next == "h" { mapped = "D"; i += 1 }
            else if c == "p" && next == "h" { mapped = "F"; i += 1 }
            else {
                switch c {
                case "p", "b", "m": mapped = "P"
                case "f", "v": mapped = "F"
                case "t", "d", "n": mapped = "T"
                case "s", "z": mapped = "S"
                case "k", "g", "c", "q", "x": mapped = "K"
                case "j": mapped = "J"
                case "l": mapped = "L"
                case "r": mapped = "R"
                default: mapped = nil   // vowels, h, w, y barely show on the lips
                }
            }
            if let m = mapped, out.last != m { out.append(m) }
            i += 1
        }
        return String(out)
    }

    /// Signatures shorter than this match too many ordinary words to be safe. A shorter one is
    /// still trusted when several heard words join into one of your terms ("get hub" → GitHub).
    static let minimumSignature = 4
    static let minimumJoinedSignature = 3

    /// How many letters differ between two phrases, ignoring case, spaces and punctuation.
    private static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a.lowercased().filter(\.isLetter)), y = Array(b.lowercased().filter(\.isLetter))
        var row = Array(0...y.count)
        for i in x.indices {
            var next = [i + 1]
            for j in y.indices { next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x[i] == y[j] ? 0 : 1))) }
            row = next
        }
        return row[y.count]
    }

    /// Replaces runs of 1–3 words whose signature matches one of `terms`.
    public static func correct(_ text: String, toward terms: [String]) -> String {
        let candidates = terms.compactMap { term -> (String, String)? in
            let sig = signature(term)
            return sig.count >= minimumJoinedSignature ? (sig, term) : nil
        }
        guard !candidates.isEmpty else { return text }
        let lookup = Dictionary(candidates, uniquingKeysWith: { a, _ in a })

        var tokens = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i < tokens.count {
            for span in stride(from: min(3, tokens.count - i), through: 1, by: -1) {
                let words = tokens[i..<(i + span)]
                let core = words.map { $0.trimmingCharacters(in: .punctuationCharacters) }.joined(separator: " ")
                let sig = signature(core)
                guard let term = lookup[sig], span > 1 || sig.count >= minimumSignature else { continue }
                if core.caseInsensitiveCompare(term) == .orderedSame { break }
                // Similar length only: a long phrase shouldn't collapse into a short word.
                let letters = core.filter(\.isLetter).count, termLetters = term.filter(\.isLetter).count
                guard abs(letters - termLetters) * 3 <= max(termLetters, 3) else { continue }
                // A short shape fits many everyday words ("don't know" looks like "Ankita"), so the spelling must be close too.
                if sig.count < minimumSignature && distance(core, term) * 3 > termLetters { continue }
                let trailing = String(words.last!.reversed().prefix { $0.isPunctuation }.reversed())
                tokens.replaceSubrange(i..<(i + span), with: [term + trailing])
                break
            }
            i += 1
        }
        return tokens.joined(separator: " ")
    }
}
