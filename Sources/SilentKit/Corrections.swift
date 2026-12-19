import Foundation

/// Spots when you fix a word SilentType just typed, so it can learn the right spelling.
public enum Corrections {
    public struct Found: Equatable, Sendable {
        /// What SilentType typed, e.g. "pria".
        public var from: String
        /// What you changed it to, e.g. "Priya".
        public var to: String
        /// The whole dictation as it reads after your fix.
        public var corrected: String

        public init(from: String, to: String, corrected: String) {
            self.from = from
            self.to = to
            self.corrected = corrected
        }
    }

    /// Compares the field right after pasting with the field now. Only a change inside the pasted
    /// text counts, and only when one short phrase (up to three words) was replaced by another
    /// that looks like a respelling, not a rewrite.
    public static func find(pasted: String, fieldAfterPaste before: String, fieldNow after: String) -> Found? {
        guard !pasted.isEmpty, before != after, let range = before.range(of: pasted, options: .backwards) else { return nil }
        let prefix = String(before[..<range.lowerBound]), suffix = String(before[range.upperBound...])
        guard after.hasPrefix(prefix), after.hasSuffix(suffix), after.count >= prefix.count + suffix.count else { return nil }
        let middle = String(after.dropFirst(prefix.count).dropLast(suffix.count))
        guard !middle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        func tokens(_ s: String) -> [String] {
            s.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: .punctuationCharacters) }
        }
        let a = tokens(pasted), b = tokens(middle)
        var start = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }
        let from = a[start..<endA].joined(separator: " "), to = b[start..<endB].joined(separator: " ")
        guard !from.isEmpty, !to.isEmpty, endA - start <= 3, endB - start <= 3 else { return nil }
        // Only respellings: similar letters, so finishing or rewriting a sentence isn't taken as a fix.
        guard from != to, looksLikeRespelling(from, to) else { return nil }
        return Found(from: from, to: to, corrected: middle)
    }

    static func looksLikeRespelling(_ a: String, _ b: String) -> Bool {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        if x == y { return true }   // capitals only, e.g. "github" → "GitHub"
        var prev = Array(0...y.count)
        for i in 1...max(1, x.count) where !x.isEmpty {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in stride(from: 1, through: y.count, by: 1) {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        let distance = x.isEmpty ? y.count : prev[y.count]
        return Double(distance) <= Double(max(x.count, y.count)) * 0.6
    }
}
