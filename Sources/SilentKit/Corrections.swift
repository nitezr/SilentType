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
        guard before != after, let now = pastedPart(pasted: pasted, fieldAfterPaste: before, fieldNow: after) else { return nil }
        let middle = visible(now).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !middle.isEmpty else { return nil }

        func tokens(_ s: String) -> [String] {
            visible(s).split(whereSeparator: \.isWhitespace).map { bareWord(String($0)) }.filter { !$0.isEmpty }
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

    /// What the pasted text reads as now, when everything around it is untouched.
    public static func pastedPart(pasted: String, fieldAfterPaste before: String, fieldNow after: String) -> String? {
        guard !pasted.isEmpty, let range = before.range(of: pasted, options: .backwards) else { return nil }
        let prefix = String(before[..<range.lowerBound]), suffix = String(before[range.upperBound...])
        guard after.hasPrefix(prefix), after.hasSuffix(suffix), after.count >= prefix.count + suffix.count else { return nil }
        return String(after.dropFirst(prefix.count).dropLast(suffix.count))
    }

    /// Editors put characters you can't see into their fields: stand-ins for images and buttons,
    /// zero-width spaces at the cursor. They are not something you typed.
    private static func visible(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c.value {
            case 0xFFFC, 0xFFFD: out.append(" ")
            case 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060...0x2069, 0xFEFF, 0x00AD: continue
            case 0x2018, 0x2019: out.append("'")   // apps curl quotes by themselves
            default:
                if c.properties.generalCategory == .privateUse { out.append(" ") }
                else if c.properties.generalCategory == .control, !c.properties.isWhitespace { continue }
                else { out.append(c) }
            }
        }
        return String(out)
    }

    /// The word without punctuation, symbols or emoji around it. "+" stays, for names like Notepad++.
    private static func bareWord(_ s: String) -> String {
        func counts(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "+" }
        guard s.contains(where: { $0.isLetter || $0.isNumber }),
              let first = s.firstIndex(where: counts), let last = s.lastIndex(where: counts) else { return "" }
        return String(s[first...last]).trimmingCharacters(in: CharacterSet(charactersIn: "\u{200C}\u{200D}"))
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
