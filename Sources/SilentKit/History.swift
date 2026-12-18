import Foundation

/// A record of one dictation, kept on this Mac so you (or an AI agent) can review and fix mistakes.
public struct Dictation: Codable, Equatable, Sendable {
    public var date: Date
    /// How it was dictated: voice, hybrid or silent.
    public var mode: String
    /// What the speech or lip model recognised, before cleanup (best first).
    public var raw: [String]
    public var text: String
    public var engine: String
    public var app: String?
    /// The lip clip recorded alongside, if any.
    public var clipID: String?
    /// Set when cleanup failed or fell back, with the reason.
    public var cleanupProblem: String?

    public init(date: Date = Date(), mode: String, raw: [String], text: String, engine: String, app: String?, clipID: String? = nil) {
        self.date = date
        self.mode = mode
        self.raw = raw
        self.text = text
        self.engine = engine
        self.app = app
        self.clipID = clipID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(Date.self, forKey: .date)
        mode = (try? c.decode(String.self, forKey: .mode)) ?? "silent"
        raw = (try? c.decode([String].self, forKey: .raw)) ?? []
        text = try c.decode(String.self, forKey: .text)
        engine = (try? c.decode(String.self, forKey: .engine)) ?? ""
        app = try? c.decode(String.self, forKey: .app)
        clipID = try? c.decode(String.self, forKey: .clipID)
        cleanupProblem = try? c.decode(String.self, forKey: .cleanupProblem)
    }
}

public enum History {
    static let keep = 1000

    public static func append(_ d: Dictation, days: Int = 7) {
        var all = recent(limit: keep - 1)
        if days > 0 {
            let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
            all.removeAll { $0.date < cutoff }
        }
        all.append(d)
        write(all)
    }

    /// Oldest first, at most `limit`.
    public static func recent(limit: Int = 20) -> [Dictation] {
        guard let text = try? String(contentsOf: Store.historyFile, encoding: .utf8) else { return [] }
        let all = text.split(separator: "\n").compactMap { try? Store.decoder.decode(Dictation.self, from: Data($0.utf8)) }
        return Array(all.suffix(limit))
    }

    /// Replaces the text of a dictation (when you fix it), so it can be learned from.
    public static func correct(date: Date, to text: String) {
        var all = recent(limit: keep)
        guard let i = all.firstIndex(where: { abs($0.date.timeIntervalSince(date)) < 0.001 }) else { return }
        all[i].text = text
        write(all)
    }

    public static func delete(date: Date) {
        var all = recent(limit: keep)
        all.removeAll { abs($0.date.timeIntervalSince(date)) < 0.001 }
        write(all)
    }

    /// Plain text, newest first, for saving or sharing.
    public static func exportText() -> String {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        return recent(limit: keep).reversed().map { "[\(f.string(from: $0.date))\($0.app.map { " · " + $0 } ?? "")]\n\($0.text)" }
            .joined(separator: "\n\n")
    }

    public static func clear() { try? FileManager.default.removeItem(at: Store.historyFile) }

    static func write(_ all: [Dictation]) {
        let lines = all.compactMap { try? String(data: Store.decoderFriendlyEncoder.encode($0), encoding: .utf8) }
        try? Store.ensureFolder()
        try? (lines.joined(separator: "\n") + "\n").write(to: Store.historyFile, atomically: true, encoding: .utf8)
    }
}

extension Store {
    static let decoderFriendlyEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}
