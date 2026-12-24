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

    /// Where the dictation stands in the text box it was typed into.
    public enum State: Equatable, Sendable {
        /// Every word is as SilentType typed it. Punctuation and invisible characters don't count.
        case same
        /// Some of its words are still there and some changed.
        case edited
        /// It was sent, cleared or replaced, or the box now shows something else.
        case gone
    }

    public static func state(pasted: String, fieldAfterPaste before: String, fieldNow after: String) -> State {
        guard let part = pastedPart(pasted: pasted, fieldAfterPaste: before, fieldNow: after) else { return .gone }
        let a = tokens(pasted), b = tokens(part)
        if a == b { return .same }
        let change = changed(a, b)
        return a.count > change.from.count ? .edited : .gone
    }

    /// Compares the field right after pasting with the field now. Only a fix to one word (or to how
    /// a short name is written, "silent type" → "SilentType") counts, with the rest of the
    /// dictation still around it. `isOrdinaryWord` says whether a lowercase word is plain
    /// language, which needs no remembering.
    public static func find(pasted: String, fieldAfterPaste before: String, fieldNow after: String,
                            isOrdinaryWord: (String) -> Bool = { _ in false }) -> Found? {
        guard state(pasted: pasted, fieldAfterPaste: before, fieldNow: after) == .edited,
              let now = pastedPart(pasted: pasted, fieldAfterPaste: before, fieldNow: after) else { return nil }
        let change = changed(tokens(pasted), tokens(now))
        let from = change.from.joined(separator: " "), to = change.to.joined(separator: " ")
        guard !from.isEmpty, !to.isEmpty, from != to else { return nil }

        func letters(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let sameLetters = letters(from) == letters(to) && change.from.count <= 3 && change.to.count <= 3
        let oneWord = change.to.count == 1 && change.from.count <= 2
        guard sameLetters || oneWord, looksLikeRespelling(from, to) else { return nil }
        // "there" for "their", or a capital at the start of a sentence, is editing, not a new word.
        // A new capitalised word may be a name the Mac already knows, so that still counts.
        let onlyFirstCapital = sameLetters && !to.dropFirst().contains(where: \.isUppercase)
        if change.to.count == 1, to == to.lowercased() || onlyFirstCapital, isOrdinaryWord(to.lowercased()) { return nil }
        return Found(from: from, to: to, corrected: visible(now).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// What the pasted text reads as now, when everything around it is untouched.
    private static func pastedPart(pasted: String, fieldAfterPaste before: String, fieldNow after: String) -> String? {
        guard !pasted.isEmpty, let range = before.range(of: pasted, options: .backwards) else { return nil }
        let prefix = String(before[..<range.lowerBound]), suffix = String(before[range.upperBound...])
        guard after.hasPrefix(prefix), after.hasSuffix(suffix), after.count >= prefix.count + suffix.count else { return nil }
        return String(after.dropFirst(prefix.count).dropLast(suffix.count))
    }

    private static func tokens(_ s: String) -> [String] {
        visible(s).split(whereSeparator: \.isWhitespace).map { bareWord(String($0)) }.filter { !$0.isEmpty }
    }

    /// The stretch that differs once the words shared at the start and the end are set aside.
    private static func changed(_ a: [String], _ b: [String]) -> (from: [String], to: [String]) {
        var start = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }
        return (Array(a[start..<endA]), Array(b[start..<endB]))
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
        return Double(distance) <= Double(max(x.count, y.count)) * 0.5
    }
}
