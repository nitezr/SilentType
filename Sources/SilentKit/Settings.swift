import Foundation

/// The key you hold to dictate.
public enum DictationKey: String, Codable, CaseIterable, Sendable {
    case rightOption, rightCommand, leftOption, function

    public var label: String {
        switch self {
        case .rightOption: return "Right Option ⌥"
        case .rightCommand: return "Right Command ⌘"
        case .leftOption: return "Left Option ⌥"
        case .function: return "Fn / Globe 🌐"
        }
    }

    public var short: String {
        switch self {
        case .rightOption: return "right ⌥"
        case .rightCommand: return "right ⌘"
        case .leftOption: return "left ⌥"
        case .function: return "fn"
        }
    }
}

/// Which engine tidies the lip reader's guesses into a sentence.
public enum CleanupEngine: String, Codable, CaseIterable, Sendable {
    case automatic, appleIntelligence, ollama, claude, off

    public var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .appleIntelligence: return "Apple Intelligence"
        case .ollama: return "Ollama"
        case .claude: return "Claude"
        case .off: return "Off"
        }
    }

    public var explanation: String {
        switch self {
        case .automatic: return "Uses Ollama if it's running, otherwise Apple Intelligence, otherwise Claude if you added a key."
        case .appleIntelligence: return "Apple's on-device model. Private, free, no setup. Built into macOS 26."
        case .ollama: return "A local model you run with Ollama. Private and usually the most accurate offline."
        case .claude: return "Anthropic's Claude Haiku in the cloud. Needs an API key; only text is sent, never video."
        case .off: return "Types the lip reader's best guess with basic capitals and punctuation."
        }
    }
}

/// Everything you can change in SilentType, stored as JSON so the command-line tool and AI agents
/// can read and change it too.
public struct Settings: Codable, Equatable, Sendable {
    public var dictationKey: DictationKey = .rightOption
    /// AVCaptureDevice unique ID; nil picks the built-in camera.
    public var cameraID: String?
    public var showPreview = true
    public var cleanup: CleanupEngine = .automatic
    public var ollamaModel = "qwen3:4b-instruct"
    public var ollamaURL = "http://127.0.0.1:11434"
    public var saveHistory = true
    public var launchAtLogin = true
    public var finishedWelcome = false

    public init() {}

    public init(from decoder: Decoder) throws {
        // Missing keys keep their defaults, so older files and hand edits never break.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        dictationKey = (try? c.decode(DictationKey.self, forKey: .dictationKey)) ?? d.dictationKey
        cameraID = try? c.decode(String.self, forKey: .cameraID)
        showPreview = (try? c.decode(Bool.self, forKey: .showPreview)) ?? d.showPreview
        cleanup = (try? c.decode(CleanupEngine.self, forKey: .cleanup)) ?? d.cleanup
        ollamaModel = (try? c.decode(String.self, forKey: .ollamaModel)) ?? d.ollamaModel
        ollamaURL = (try? c.decode(String.self, forKey: .ollamaURL)) ?? d.ollamaURL
        saveHistory = (try? c.decode(Bool.self, forKey: .saveHistory)) ?? d.saveHistory
        launchAtLogin = (try? c.decode(Bool.self, forKey: .launchAtLogin)) ?? d.launchAtLogin
        finishedWelcome = (try? c.decode(Bool.self, forKey: .finishedWelcome)) ?? d.finishedWelcome
    }

    public static func load() -> Settings { Store.load(Settings.self, from: Store.settingsFile) ?? Settings() }
    public func save() throws { try Store.save(self, to: Store.settingsFile) }

    /// Sets one setting from text, for the command line and MCP. Returns a message on bad input.
    public mutating func set(_ key: String, to value: String) -> String? {
        func bool() -> Bool? { ["true", "yes", "on", "1"].contains(value.lowercased()) ? true
            : ["false", "no", "off", "0"].contains(value.lowercased()) ? false : nil }
        switch key {
        case "dictationKey":
            guard let v = DictationKey(rawValue: value) else {
                return "dictationKey must be one of \(DictationKey.allCases.map(\.rawValue).joined(separator: ", "))"
            }
            dictationKey = v
        case "cameraID": cameraID = value.isEmpty || value == "auto" ? nil : value
        case "cleanup":
            guard let v = CleanupEngine(rawValue: value) else {
                return "cleanup must be one of \(CleanupEngine.allCases.map(\.rawValue).joined(separator: ", "))"
            }
            cleanup = v
        case "ollamaModel": ollamaModel = value
        case "ollamaURL": ollamaURL = value
        case "showPreview", "saveHistory", "launchAtLogin":
            guard let b = bool() else { return "\(key) must be true or false" }
            if key == "showPreview" { showPreview = b } else if key == "saveHistory" { saveHistory = b } else { launchAtLogin = b }
        default:
            return "Unknown setting \(key). Known: \(Self.editableKeys.joined(separator: ", "))"
        }
        return nil
    }

    public static let editableKeys = ["dictationKey", "cameraID", "showPreview", "cleanup", "ollamaModel",
                                      "ollamaURL", "saveHistory", "launchAtLogin"]
}
