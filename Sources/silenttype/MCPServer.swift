import Foundation
import SilentKit

/// A minimal Model Context Protocol server over stdio (newline-delimited JSON-RPC 2.0).
/// It exposes SilentType's vocabulary, settings and history as tools an AI agent can call.
struct MCPServer {
    static let protocolVersion = "2025-06-18"

    struct Tool {
        let name: String
        let description: String
        let schema: [String: Any]
        let run: ([String: Any]) throws -> String
    }

    struct ToolError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    func run() {
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty,
                  let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let reply = handle(message) { send(reply) }
        }
    }

    func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }

    func handle(_ message: [String: Any]) -> [String: Any]? {
        let id = message["id"]
        let method = message["method"] as? String ?? ""
        let params = message["params"] as? [String: Any] ?? [:]
        guard let id else { return nil }   // notifications need no reply
        func result(_ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": r] }
        func error(_ code: Int, _ text: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]]
        }

        switch method {
        case "initialize":
            return result([
                "protocolVersion": Self.protocolVersion,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "silenttype", "version": "1.0.0"],
                "instructions": "Manage SilentType, a silent lip-reading dictation app for macOS. Add the user's "
                    + "names, products and jargon as words; add fixes for phrases the lip reader keeps getting "
                    + "wrong (check recent_dictations to find them). Changes apply to the next dictation.",
            ])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": tools.map { ["name": $0.name, "description": $0.description, "inputSchema": $0.schema] }])
        case "tools/call":
            guard let name = params["name"] as? String, let tool = tools.first(where: { $0.name == name }) else {
                return error(-32602, "Unknown tool")
            }
            do {
                let text = try tool.run(params["arguments"] as? [String: Any] ?? [:])
                return result(["content": [["type": "text", "text": text]]])
            } catch {
                return result(["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default:
            return error(-32601, "Method not found: \(method)")
        }
    }

    // MARK: Tools

    var tools: [Tool] {
        let strings: [String: Any] = ["type": "array", "items": ["type": "string"]]
        return [
            Tool(name: "list_vocabulary",
                 description: "List the user's words and fixes (heard -> write).",
                 schema: ["type": "object", "properties": [String: Any]()]) { _ in
                let v = Vocabulary.load()
                return Self.json(["words": v.words, "fixes": v.replacements.map { ["heard": $0.heard, "write": $0.write] }])
            },
            Tool(name: "add_words",
                 description: "Add words SilentType should know: names, products, jargon. Duplicates are skipped.",
                 schema: ["type": "object", "properties": ["words": strings], "required": ["words"]]) { args in
                var v = Vocabulary.load()
                let added = v.add(words: args["words"] as? [String] ?? [])
                try v.save()
                return "Added \(added.count) of \((args["words"] as? [String])?.count ?? 0) word(s)."
            },
            Tool(name: "remove_words",
                 description: "Remove words from the vocabulary.",
                 schema: ["type": "object", "properties": ["words": strings], "required": ["words"]]) { args in
                var v = Vocabulary.load()
                let removed = v.remove(words: args["words"] as? [String] ?? [])
                try v.save()
                return "Removed \(removed.count) word(s)."
            },
            Tool(name: "add_fixes",
                 description: "Add fixes for phrases the lip reader gets wrong. Each fix replaces 'heard' with 'write'.",
                 schema: ["type": "object", "required": ["fixes"], "properties": ["fixes": [
                    "type": "array",
                    "items": ["type": "object", "required": ["heard", "write"],
                              "properties": ["heard": ["type": "string"], "write": ["type": "string"]]]]]]) { args in
                let fixes = (args["fixes"] as? [[String: Any]] ?? []).compactMap { f -> Vocabulary.Replacement? in
                    guard let h = f["heard"] as? String, let w = f["write"] as? String else { return nil }
                    return .init(heard: h, write: w)
                }
                var v = Vocabulary.load()
                let n = v.add(replacements: fixes)
                try v.save()
                return "Saved \(n) fix(es)."
            },
            Tool(name: "remove_fixes",
                 description: "Remove fixes by the 'heard' text.",
                 schema: ["type": "object", "properties": ["heard": strings], "required": ["heard"]]) { args in
                var v = Vocabulary.load()
                let n = v.remove(heard: args["heard"] as? [String] ?? [])
                try v.save()
                return "Removed \(n) fix(es)."
            },
            Tool(name: "get_settings",
                 description: "Show SilentType's settings.",
                 schema: ["type": "object", "properties": [String: Any]()]) { _ in
                let data = try JSONEncoder().encode(Settings.load())
                return String(decoding: data, as: UTF8.self)
            },
            Tool(name: "update_settings",
                 description: "Change settings. Keys: \(Settings.editableKeys.joined(separator: ", ")). "
                    + "cleanup is one of \(CleanupEngine.allCases.map(\.rawValue).joined(separator: ", ")); "
                    + "dictationKey is one of \(DictationKey.allCases.map(\.rawValue).joined(separator: ", ")).",
                 schema: ["type": "object", "properties": ["changes": [
                    "type": "object", "additionalProperties": ["type": ["string", "boolean"]]]],
                    "required": ["changes"]]) { args in
                var s = Settings.load()
                for (key, value) in args["changes"] as? [String: Any] ?? [:] {
                    if let problem = s.set(key, to: "\(value)") { throw ToolError(problem) }
                }
                try s.save()
                return "Settings saved."
            },
            Tool(name: "lip_learning_status",
                 description: "How far SilentType has got learning the user's lips: clips recorded and the latest "
                    + "lip-reading word accuracy (0 to 1), when speaking aloud and, if measured, when mouthing silently. "
                    + "No number of clips guarantees a certain accuracy.",
                 schema: ["type": "object", "properties": [String: Any]()]) { _ in
                let state = Learning.load()
                return Self.json(["clips": ClipStore.count, "wordAccuracy": state.latest?.wordAccuracy ?? 0,
                             "silentWordAccuracy": state.silentCheck.map { $0.wordAccuracy as Any } ?? NSNull(), "adapterInstalled": state.adapterInstalled])
            },
            Tool(name: "recent_dictations",
                 description: "The user's recent dictations: what the speech or lip model recognised (raw) and the final "
                    + "text. Use them to spot words to add or fixes to make.",
                 schema: ["type": "object", "properties": ["limit": ["type": "integer", "minimum": 1, "maximum": 200]]]) { args in
                let e = JSONEncoder()
                e.dateEncodingStrategy = .iso8601
                let data = try e.encode(History.recent(limit: args["limit"] as? Int ?? 20))
                return String(decoding: data, as: UTF8.self)
            },
        ]
    }

    static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
