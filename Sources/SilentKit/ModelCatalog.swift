import Foundation

/// A model SilentType can use, described the way the Models page shows it.
public struct ModelInfo: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case voice, lips, cleanup }

    public let id: String
    public let kind: Kind
    public let name: String
    public let publisher: String
    public let bestFor: String
    /// 1–5 dots.
    public let speed: Int
    public let accuracy: Int
    public let downloadMB: Int
    public let ramMB: Int
    public let languages: String
    public let runsOn: String
    public let license: String
    public let badges: [String]
    /// False for models listed so you know they exist but SilentType can't run yet.
    public let available: Bool
}

public enum ModelCatalog {
    public static let voice: [ModelInfo] = [
        ModelInfo(id: "parakeet-tdt-v3", kind: .voice, name: "Parakeet TDT v3", publisher: "NVIDIA",
                  bestFor: "Fast, accurate dictation. The default.", speed: 5, accuracy: 4,
                  downloadMB: 480, ramMB: 800, languages: "English + 24 European languages",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["Recommended", "Fastest"], available: true),
        ModelInfo(id: "parakeet-tdt-v2", kind: .voice, name: "Parakeet TDT v2", publisher: "NVIDIA",
                  bestFor: "English only, slightly more accurate on English.", speed: 5, accuracy: 5,
                  downloadMB: 470, ramMB: 800, languages: "English",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["Most accurate (English)"], available: true),
    ]

    public static let lips: [ModelInfo] = [
        ModelInfo(id: "auto-avsr-vsr", kind: .lips, name: "Auto-AVSR lip reader", publisher: "Imperial College / Meta AI research",
                  bestFor: "The starting point SilentType tunes to your lips.", speed: 4, accuracy: 2,
                  downloadMB: 250, ramMB: 1000, languages: "English",
                  runsOn: "Neural Engine + GPU", license: "Research use only",
                  badges: ["Base"], available: true),
        ModelInfo(id: "my-lip-adapter", kind: .lips, name: "My lip adapter", publisher: "Trained on this Mac",
                  bestFor: "Your personal layer, learned from your own dictations.", speed: 4, accuracy: 0,
                  downloadMB: 0, ramMB: 50, languages: "English",
                  runsOn: "Neural Engine + GPU", license: "Yours",
                  badges: ["Personal"], available: false),
    ]

    public static let cleanup: [ModelInfo] = [
        ModelInfo(id: "apple-intelligence", kind: .cleanup, name: "Apple Intelligence", publisher: "Apple",
                  bestFor: "Built in, no download.", speed: 4, accuracy: 3,
                  downloadMB: 0, ramMB: 0, languages: "English and more",
                  runsOn: "Neural Engine", license: "Part of macOS",
                  badges: ["No download"], available: true),
        ModelInfo(id: "ollama", kind: .cleanup, name: "Ollama", publisher: "Your installed models",
                  bestFor: "Uses a model you already have in Ollama. SilentType never downloads one.", speed: 4, accuracy: 4,
                  downloadMB: 0, ramMB: 0, languages: "Depends on model",
                  runsOn: "This Mac (Ollama)", license: "Depends on model",
                  badges: ["On this Mac"], available: true),
        ModelInfo(id: "openai", kind: .cleanup, name: "OpenAI", publisher: "Your API key",
                  bestFor: "Cloud cleanup with your own key. Sends text only, never audio or video.", speed: 4, accuracy: 5,
                  downloadMB: 0, ramMB: 0, languages: "Many",
                  runsOn: "Cloud", license: "OpenAI terms",
                  badges: ["Cloud"], available: true),
        ModelInfo(id: "anthropic", kind: .cleanup, name: "Anthropic Claude", publisher: "Your API key",
                  bestFor: "Cloud cleanup with your own key. Sends text only, never audio or video.", speed: 4, accuracy: 5,
                  downloadMB: 0, ramMB: 0, languages: "Many",
                  runsOn: "Cloud", license: "Anthropic terms",
                  badges: ["Cloud"], available: true),
    ]

    public static var all: [ModelInfo] { voice + lips + cleanup }
}
