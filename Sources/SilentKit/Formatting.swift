import Foundation

/// Spoken formatting commands, applied after cleanup so no model can drop them.
/// "new line" → line break, "new paragraph" → blank line, "bullet point" → "• ".
public enum SpokenFormatting {
    public static let commands: [(say: String, does: String)] = [
        ("new line", "Starts a new line"),
        ("new paragraph", "Leaves a blank line"),
        ("bullet point", "Starts a bulleted line"),
    ]

    public static func apply(_ text: String) -> String {
        var s = text
        let rules: [(String, String)] = [
            (#"\s*\b(?:new|next) paragraph\b[,.;:]?\s*"#, "\n\n"),
            (#"\s*\b(?:new|next) line\b[,.;:]?\s*"#, "\n"),
            (#"\s*\bbullet point\b[,.;:]?\s*"#, "\n• "),
        ]
        for (pattern, replacement) in rules {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        // Capitalise the first letter after each break, and drop breaks at the very start.
        var out = ""
        var capitalise = false
        for ch in s {
            if ch == "\n" { capitalise = true; out.append(ch); continue }
            if capitalise, ch.isLetter { out.append(contentsOf: ch.uppercased()); capitalise = false; continue }
            if capitalise, !ch.isWhitespace, ch != "•" { capitalise = false }
            out.append(ch)
        }
        while out.hasPrefix("\n") { out.removeFirst() }
        return out.replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
    }
}

/// Running totals for the Home screen: words dictated, time spoken, time saved.
public struct UsageStats: Codable, Equatable, Sendable {
    public var totalWords = 0
    public var totalDictations = 0
    public var speakingSeconds: Double = 0
    /// Words per day, keyed "yyyy-MM-dd".
    public var days: [String: Int] = [:]

    public init() {}

    static var file: URL { Store.folder.appendingPathComponent("stats.json") }
    public static func load() -> UsageStats { Store.load(UsageStats.self, from: file) ?? UsageStats() }

    static func dayKey(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    public static func record(text: String, seconds: Double) {
        var s = load()
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        s.totalWords += words
        s.totalDictations += 1
        s.speakingSeconds += seconds
        s.days[dayKey(), default: 0] += words
        try? Store.save(s, to: file)
    }

    public var today: Int { days[Self.dayKey()] ?? 0 }
    /// Average speaking speed, words per minute.
    public var wordsPerMinute: Int { speakingSeconds > 5 ? Int(Double(totalWords) / (speakingSeconds / 60)) : 0 }
    /// Minutes saved compared with typing at 40 words a minute.
    public var minutesSaved: Int { max(0, Int(Double(totalWords) / 40 - speakingSeconds / 60)) }
    /// Words for each of the last `n` days, oldest first.
    public func lastDays(_ n: Int) -> [Int] {
        (0..<n).reversed().map { i in days[Self.dayKey(Date().addingTimeInterval(-Double(i) * 86400))] ?? 0 }
    }
}
