import Foundation

/// How text should read in a given app.
public enum AppStyle: String, Codable, CaseIterable, Sendable {
    /// Normal sentences with capitals and punctuation.
    case standard
    /// Chat: relaxed, no full stop at the end of a one-line message.
    case casual
    /// Email and documents: complete, polite sentences.
    case formal
    /// Code editors and terminals: keep identifiers exactly, no added punctuation, no rewording.
    case code
    /// Type exactly what was recognised. No cleanup.
    case verbatim

    public var label: String {
        switch self {
        case .standard: return "Standard"
        case .casual: return "Casual chat"
        case .formal: return "Formal"
        case .code: return "Code"
        case .verbatim: return "Exactly as said"
        }
    }

    /// One line added to the cleanup instructions.
    public var instruction: String {
        switch self {
        case .standard: return "Write normal sentences with correct capitals and punctuation."
        case .casual: return "This is a chat message: keep it relaxed and short, and leave off the final full stop."
        case .formal: return "This is an email or document: write complete, polite sentences."
        case .code: return "This is a code editor or terminal: keep names, symbols and commands exactly, do not add punctuation or reword."
        case .verbatim: return "Change nothing."
        }
    }
}

/// Which style each app gets, and which apps SilentType never reads.
public enum OutputRules {
    public static let defaults: [String: AppStyle] = [
        "com.tinyspeck.slackmacgap": .casual,
        "com.hnc.Discord": .casual,
        "net.whatsapp.WhatsApp": .casual,
        "ru.keepcoder.Telegram": .casual,
        "com.apple.MobileSMS": .casual,
        "com.larksuite.lark": .casual,
        "com.apple.mail": .formal,
        "com.microsoft.Outlook": .formal,
        "com.microsoft.Word": .formal,
        "com.apple.iWork.Pages": .formal,
        "com.apple.dt.Xcode": .code,
        "com.microsoft.VSCode": .code,
        "com.todesktop.230313mzl4w4u92": .code,   // Cursor
        "dev.zed.Zed": .code,
        "com.apple.Terminal": .code,
        "com.googlecode.iterm2": .code,
        "com.mitchellh.ghostty": .code,
        "dev.warp.Warp-Stable": .code,
    ]

    /// Password managers and banking apps: no screen context, ever.
    public static let defaultPrivateApps = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords",
    ]

    /// The apps shown under Prompts › Dictation key: the user's list, or (before they edit it) the
    /// starter apps that are installed plus any app already given a style or prompt.
    public static func modeApps(settings: Settings, installed: (String) -> Bool) -> [String] {
        if let list = settings.modeApps { return list }
        let starters = defaults.keys.filter(installed).sorted()
        let extra = Set(settings.appStyles.keys).union(settings.appPrompts.keys).subtracting(starters).sorted()
        return starters + extra
    }

    public static func style(for bundleID: String?, settings: Settings) -> AppStyle {
        guard let bundleID else { return .standard }
        return settings.appStyles[bundleID] ?? (settings.modeApps == nil ? defaults[bundleID] : nil) ?? .standard
    }
}
