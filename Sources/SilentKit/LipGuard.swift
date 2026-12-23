import Foundation

/// Checks that a cleaned-up silent dictation still matches what the lip reader saw.
///
/// Cleanup is meant to swap words for ones that look the same on the lips. A language model given
/// poor guesses can also write a fluent sentence you never said, and that is worse than a clumsy one.
enum LipGuard {
    /// True when enough of `text` looks like something in the guesses.
    static func supports(_ text: String, guesses: [String]) -> Bool {
        let heard = guesses.map(Learning.words).filter { !$0.isEmpty }
        let wrote = Learning.words(text)
        guard let longest = heard.map(\.count).max(), let shortest = heard.map(\.count).min() else { return true }
        guard !wrote.isEmpty, wrote.count <= longest * 3 / 2 + 2, wrote.count * 2 + 2 >= shortest else { return false }

        // Neighbours are joined too, so "get hub" supports "GitHub" and "github" supports "get hub".
        let seen = Set(heard.flatMap(shapes))
        let exact = Set(heard.flatMap { $0 })
        var checked = 0, invented = 0
        for (i, word) in wrote.enumerated() {
            let shape = LookAlike.signature(word)
            // Short words ("a", "you", "4") hardly show on the lips, and the reader often drops them.
            guard shape.count >= 2 else { continue }
            checked += 1
            if exact.contains(word) || seen.contains(where: { alike(shape, $0) }) { continue }
            let joined = [i - 1, i].filter { $0 >= 0 && $0 + 1 < wrote.count }.map { LookAlike.signature(wrote[$0] + wrote[$0 + 1]) }
            if joined.contains(where: { $0.count >= 3 && seen.contains($0) }) { continue }
            invented += 1
        }
        // One odd word is fine in a sentence, but not when it's most of what was written.
        return invented == 0 || (invented == 1 && checked >= 3) || invented * 5 <= checked * 2
    }

    private static func shapes(_ words: [String]) -> [String] {
        words.indices.flatMap { i in
            (1...3).filter { i + $0 <= words.count }.map { LookAlike.signature(words[i..<(i + $0)].joined()) }
        }
    }

    /// The same mouth shapes, allowing one slip in a medium word and two in a long one.
    private static func alike(_ a: String, _ b: String) -> Bool {
        let slips = a.count < 4 ? 0 : a.count < 7 ? 1 : 2
        guard abs(a.count - b.count) <= slips else { return false }
        if slips == 0 { return a == b }
        let x = Array(a), y = Array(b)
        var row = Array(0...y.count)
        for i in 1...x.count {
            var next = [i]
            for j in stride(from: 1, through: y.count, by: 1) {
                next.append(min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)))
            }
            row = next
        }
        return row[y.count] <= slips
    }
}
