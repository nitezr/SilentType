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
        ModelInfo(id: "parakeet-ultra", kind: .voice, name: "Parakeet Ultra", publisher: "FluidInference (from NVIDIA Parakeet v3)",
                  bestFor: "Parakeet v3 trained further for fewer mistakes, at the same speed.", speed: 5, accuracy: 5,
                  downloadMB: 603, ramMB: 850, languages: "English + 24 European languages",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["Recommended", "Most accurate"], available: true),
        ModelInfo(id: "parakeet-tdt-v3", kind: .voice, name: "Parakeet TDT v3", publisher: "NVIDIA",
                  bestFor: "Fast, accurate dictation.", speed: 5, accuracy: 4,
                  downloadMB: 480, ramMB: 800, languages: "English + 24 European languages",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["Fastest"], available: true),
        ModelInfo(id: "parakeet-tdt-v2", kind: .voice, name: "Parakeet TDT v2", publisher: "NVIDIA",
                  bestFor: "English only, slightly more accurate on English.", speed: 5, accuracy: 5,
                  downloadMB: 470, ramMB: 800, languages: "English",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["English"], available: true),
        ModelInfo(id: "nemotron-multilingual", kind: .voice, name: "Nemotron 3.5 Multilingual", publisher: "NVIDIA, Core ML build by FluidInference",
                  bestFor: "One model for English, Spanish, French, Italian, Portuguese, German, Chinese and Japanese.", speed: 4, accuracy: 4,
                  downloadMB: 634, ramMB: 900, languages: "8 languages",
                  runsOn: "Neural Engine", license: "OpenMDW-1.1, commercial use OK",
                  badges: ["Multilingual"], available: true),
        ModelInfo(id: "fluid-speech-pro", kind: .voice, name: "Fluid Speech Pro", publisher: "FluidVoice Labs",
                  bestFor: "FluidVoice's own tuned Parakeet for dictation.", speed: 5, accuracy: 5,
                  downloadMB: 622, ramMB: 850, languages: "English + European languages",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: [], available: false),
        ModelInfo(id: "fluid-speech-mini", kind: .voice, name: "Fluid Speech Mini", publisher: "FluidVoice Labs",
                  bestFor: "Small and quick, for older Macs.", speed: 5, accuracy: 3,
                  downloadMB: 242, ramMB: 400, languages: "English",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["Smallest"], available: false),
        ModelInfo(id: "cohere-transcribe-nano", kind: .voice, name: "Cohere Transcribe 2.0 Nano", publisher: "Cohere, Core ML build by FluidInference",
                  bestFor: "Strong on accents and noisy rooms.", speed: 4, accuracy: 5,
                  downloadMB: 505, ramMB: 900, languages: "14 languages",
                  runsOn: "Neural Engine", license: "Apache-2.0, commercial use OK",
                  badges: [], available: false),
        ModelInfo(id: "parakeet-unified-en", kind: .voice, name: "Parakeet Unified EN (streaming)", publisher: "NVIDIA, Core ML build by FluidInference",
                  bestFor: "Shows words as you speak them.", speed: 5, accuracy: 4,
                  downloadMB: 586, ramMB: 800, languages: "English",
                  runsOn: "Neural Engine", license: "CC-BY-4.0, commercial use OK",
                  badges: ["Live"], available: false),
        ModelInfo(id: "apple-speech", kind: .voice, name: "Apple SpeechTranscriber", publisher: "Apple",
                  bestFor: "Built into macOS. Works straight away with nothing to download.", speed: 4, accuracy: 4,
                  downloadMB: 0, ramMB: 0, languages: "English and many more",
                  runsOn: "Neural Engine", license: "Part of macOS",
                  badges: ["No download"], available: true),
    ]

    public static let lips: [ModelInfo] = [
        ModelInfo(id: "auto-avsr-vsr", kind: .lips, name: "Main lip reader", publisher: "Imperial College / Meta AI research",
                  bestFor: "Auto-AVSR. Reads your mouth, and is the base your adapter tunes.", speed: 4, accuracy: 2,
                  downloadMB: 220, ramMB: 1000, languages: "English",
                  runsOn: "Neural Engine + GPU", license: "Research use only",
                  badges: ["Base"], available: true),
        ModelInfo(id: "my-lip-adapter", kind: .lips, name: "Your lip adapter", publisher: "Trained on this Mac",
                  bestFor: "Tunes the main reader to your lips. Learned from your own dictations.", speed: 4, accuracy: 0,
                  downloadMB: 0, ramMB: 50, languages: "English",
                  runsOn: "Neural Engine + GPU", license: "Yours",
                  badges: ["Personal"], available: false),
        ModelInfo(id: "flare-large", kind: .lips, name: "Second lip reader", publisher: "Jing-Xuan Zhang",
                  bestFor: "Optional. FLARE reads your whole face next to the main reader. Together they get more words right, but take about a second longer.", speed: 2, accuracy: 3,
                  downloadMB: 351, ramMB: 0, languages: "English",
                  runsOn: "CPU + GPU", license: "MIT (some training data is research only)",
                  badges: ["Optional"], available: true),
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
        ModelInfo(id: "s1-mini", kind: .cleanup, name: "S1-mini", publisher: "Superwhisper",
                  bestFor: "A tiny model made only for cleaning up dictation: removes fillers, keeps your corrections, writes numbers, dates and emails properly. Runs inside SilentType.", speed: 5, accuracy: 4,
                  downloadMB: 484, ramMB: 700, languages: "English",
                  runsOn: "This Mac (built in)", license: "Apache-2.0",
                  badges: ["Fastest", "On this Mac"], available: true),
        ModelInfo(id: "openai", kind: .cleanup, name: "OpenAI", publisher: "Your API key",
                  bestFor: "Cloud cleanup with your own key. Sends your words and vocabulary, never audio, video or your screen.", speed: 4, accuracy: 5,
                  downloadMB: 0, ramMB: 0, languages: "Many",
                  runsOn: "Cloud", license: "OpenAI terms",
                  badges: ["Cloud"], available: true),
        ModelInfo(id: "anthropic", kind: .cleanup, name: "Anthropic Claude", publisher: "Your API key",
                  bestFor: "Cloud cleanup with your own key. Sends your words and vocabulary, never audio, video or your screen.", speed: 4, accuracy: 5,
                  downloadMB: 0, ramMB: 0, languages: "Many",
                  runsOn: "Cloud", license: "Anthropic terms",
                  badges: ["Cloud"], available: true),
    ]

    public static var all: [ModelInfo] { voice + lips + cleanup }
}
