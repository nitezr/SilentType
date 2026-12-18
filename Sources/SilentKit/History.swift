import Foundation

/// A record of one dictation, kept on this Mac so you (or an AI agent) can review mistakes.
public struct Dictation: Codable, Equatable, Sendable {
    public var date: Date
    public var guesses: [String]
    public var text: String
    public var engine: String
    public var app: String?

    public init(date: Date = Date(), guesses: [String], text: String, engine: String, app: String?) {
        self.date = date
        self.guesses = guesses
        self.text = text
        self.engine = engine
        self.app = app
    }
}

public enum History {
    static let keep = 200

    public static func append(_ d: Dictation) {
        var all = recent(limit: keep - 1)
        all.append(d)
        let lines = all.compactMap { try? String(data: Store.decoderFriendlyEncoder.encode($0), encoding: .utf8) }
        try? Store.ensureFolder()
        try? (lines.joined(separator: "\n") + "\n").write(to: Store.historyFile, atomically: true, encoding: .utf8)
    }

    /// Oldest first, at most `limit`.
    public static func recent(limit: Int = 20) -> [Dictation] {
        guard let text = try? String(contentsOf: Store.historyFile, encoding: .utf8) else { return [] }
        let all = text.split(separator: "\n").compactMap { try? Store.decoder.decode(Dictation.self, from: Data($0.utf8)) }
        return Array(all.suffix(limit))
    }

    public static func clear() { try? FileManager.default.removeItem(at: Store.historyFile) }
}

extension Store {
    static let decoderFriendlyEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}
