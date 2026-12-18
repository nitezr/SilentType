import Foundation

/// Where SilentType keeps its files. The app, the `silenttype` command and the MCP server all read
/// and write the same folder, so a change from any of them shows up everywhere.
public enum Store {
    public static var folder: URL {
        if let override = ProcessInfo.processInfo.environment["SILENTTYPE_HOME"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SilentType", isDirectory: true)
    }

    public static var settingsFile: URL { folder.appendingPathComponent("settings.json") }
    public static var vocabularyFile: URL { folder.appendingPathComponent("vocabulary.json") }
    public static var historyFile: URL { folder.appendingPathComponent("history.jsonl") }
    /// Small grey mouth clips recorded during voice dictation, with what you said. Never leaves this Mac.
    public static var clipsFolder: URL { folder.appendingPathComponent("LipClips", isDirectory: true) }
    public static var learningFile: URL { folder.appendingPathComponent("learning.json") }
    /// Downloaded speech and lip models.
    public static var modelsFolder: URL { folder.appendingPathComponent("Models", isDirectory: true) }

    static func ensureFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try ensureFolder()
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
