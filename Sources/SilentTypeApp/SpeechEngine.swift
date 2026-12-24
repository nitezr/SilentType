import FluidAudio
import Foundation
import SilentKit

/// On-device speech recognition. Uses a Parakeet model when you've downloaded one (fastest,
/// most accurate) and Apple's built-in speech recognition otherwise. Nothing is ever downloaded
/// from here: Parakeet models download only when you click Download on the Models page.
actor SpeechEngine {
    enum State: Equatable {
        case notLoaded
        case downloading
        case loading
        case ready
        case failed(String)
    }

    private(set) var state: State = .notLoaded
    private var manager: AsrManager?
    private var nemotron: StreamingNemotronMultilingualAsrManager?
    /// An AppleSpeech (macOS 26+), kept untyped so this type builds for older systems.
    private var apple: AnyObject?
    @available(macOS 26, *) private var appleSpeech: AppleSpeech? { apple as? AppleSpeech }
    private var loadedModel: String?
    /// The model actually running (may be Apple's when the chosen Parakeet isn't downloaded).
    private(set) var activeModel: String?
    private var vocabulary: [String] = []
    /// Your main language: Apple's speech (when it's the active engine) is set up for it.
    private var mainLanguage = Languages.english
    /// Apple speech set up for your other language, when the chosen model doesn't cover it.
    private var otherApple: [String: AnyObject] = [:]

    /// Which engine hears a language.
    enum Route: Equatable {
        /// The chosen voice model (its catalog id).
        case model(String)
        /// Apple's speech built into macOS.
        case apple
        /// Nothing on this Mac can recognise it.
        case unavailable
    }

    func prepare(model id: String, language: String = Languages.english) async {
        if loadedModel == id, mainLanguage == language, state == .ready { return }
        if mainLanguage != language { otherApple = [:] }
        mainLanguage = language
        state = .loading
        if id == NemotronModel.id, NemotronModel.isOnThisMac {
            do {
                let n = StreamingNemotronMultilingualAsrManager()
                try await n.loadModels(from: NemotronModel.folder)
                _ = try? await n.process(samples: [Float](repeating: 0, count: 16_000))
                _ = try? await n.finish()
                await n.reset()
                nemotron = n
                manager = nil
                apple = nil
                loadedModel = id
                activeModel = id
                state = .ready
                if !vocabulary.isEmpty { await applyVocabulary() }
                return
            } catch {
                // Fall through to Apple's speech so dictation still works.
            }
        }
        // Use the chosen Parakeet model only if it's already on this Mac. Never download here.
        if let version = VoiceDownloads.version(for: id),
           AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: version), version: version) {
            do {
                let models = try await AsrModels.loadFromCache(version: version)
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                // Warm up so the first real dictation is fast.
                var warm = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
                _ = try? await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &warm)
                self.manager = manager
                apple = nil
                nemotron = nil
                loadedModel = id
                activeModel = id
                state = .ready
                if !vocabulary.isEmpty { await applyVocabulary() }
                return
            } catch {
                // Fall through to Apple's speech so dictation still works.
            }
        }
        guard #available(macOS 26, *) else {
            state = .failed("Download a voice model on the Models page to start dictating.")
            return
        }
        do {
            let apple = AppleSpeech(language: language)
            try await apple.prepare()
            await apple.setVocabulary(vocabulary)
            self.apple = apple
            manager = nil
            nemotron = nil
            loadedModel = id
            activeModel = "apple-speech"
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func setVocabulary(_ words: [String]) async {
        guard words != vocabulary else { return }
        vocabulary = words
        await applyVocabulary()
    }

    private func applyVocabulary() async {
        if #available(macOS 26, *) {
            await appleSpeech?.setVocabulary(vocabulary)
            for case let a as AppleSpeech in otherApple.values { await a.setVocabulary(vocabulary) }
        }
        if let nemotron { await nemotron.setCustomVocabulary(vocabulary.prefix(300).map { CustomVocabularyTerm(text: $0) }) }
        // Not for Ultra: a long word list made it mishear ordinary words in noisy sound (76 wrong instead
        // of 51 in 1,002 on test voices) and it got no more names right. Cleanup still gets your words.
        guard let manager, loadedModel == "parakeet-tdt-v3" else { return }
        await manager.setCustomVocabulary(vocabulary.prefix(300).map { CustomVocabularyTerm(text: $0) })
    }

    /// The engine that would hear this language right now.
    func route(for language: String) async -> Route {
        if let model = activeModel, model != "apple-speech", Languages.voiceModel(model, covers: language) == true { return .model(model) }
        if #available(macOS 26, *), await AppleSpeech.supports(language) { return .apple }
        return .unavailable
    }

    /// Gets a language ready ahead of the first dictation in it. When Apple's speech will hear it
    /// and its model isn't on this Mac yet, macOS fetches it now. Only called after you pick a language.
    func warm(language: String) async {
        guard await route(for: language) == .apple, language != mainLanguage || activeModel != "apple-speech" else { return }
        if #available(macOS 26, *) { _ = try? await otherAppleSpeech(language) }
    }

    @available(macOS 26, *)
    private func otherAppleSpeech(_ language: String) async throws -> AppleSpeech {
        if let a = otherApple[language] as? AppleSpeech { return a }
        let a = AppleSpeech(language: language)
        try await a.prepare()
        await a.setVocabulary(vocabulary)
        otherApple[language] = a
        return a
    }

    /// Like `transcribe`, but never answers in a language you didn't pick. Models that know many
    /// languages guess the language from the sound, and with a whisper or a noisy start they can
    /// guess wrong and write made-up German or Polish. Returns "" when nothing sensible was heard.
    func hear(_ samples: [Float], language: String? = nil) async throws -> String {
        let language = language ?? mainLanguage
        let first = try await transcribe(samples, language: language)
        guard !first.isEmpty, await knowsOtherLanguages(language), !matches(first, language) else { return first }
        // Apple's speech listens for one language only. Use it when macOS already has it.
        if #available(macOS 26, *), await AppleSpeech.isInstalled(language),
           let again = try? await otherAppleSpeech(language).transcribe(samples), !again.isEmpty, matches(again, language) {
            return again
        }
        // Otherwise listen again without the opening, where the wrong guess is made.
        for skip in [0.3, 0.6, 1.0] {
            let rest = Array(samples.dropFirst(Int(skip * 16_000)))
            guard rest.count >= 16_000 else { break }
            if let again = try? await transcribe(rest, language: language), !again.isEmpty, matches(again, language) { return again }
        }
        return ""
    }

    /// True when the text could be in the language, leaving your own names out of it.
    func matches(_ text: String, _ language: String) -> Bool {
        LabelCheck.matches(text, language: language, ignoring: vocabulary)
    }

    private func knowsOtherLanguages(_ language: String) async -> Bool {
        guard case .model(let id) = await route(for: language) else { return false }
        return (Languages.voiceCoverage[id]?.count ?? 1) > 1
    }

    /// 16 kHz mono samples in, text out, in the given language (your main language when nil).
    func transcribe(_ samples: [Float], language: String? = nil) async throws -> String {
        guard samples.count >= 16_000 / 4 else { return "" }
        let language = language ?? mainLanguage
        let modelCovers = activeModel.map { $0 != "apple-speech" && Languages.voiceModel($0, covers: language) == true } ?? false
        if !modelCovers, language != mainLanguage || manager != nil || nemotron != nil {
            // The chosen model doesn't speak this language: Apple's speech hears it instead.
            guard #available(macOS 26, *) else { throw SpeechError.language(Languages.name(language)) }
            guard await AppleSpeech.supports(language) else { throw SpeechError.language(Languages.name(language)) }
            return try await otherAppleSpeech(language).transcribe(samples)
        }
        if #available(macOS 26, *), let apple = appleSpeech { return try await apple.transcribe(samples) }
        if let nemotron {
            await nemotron.reset()
            _ = try await nemotron.process(samples: samples)
            let text = try await nemotron.finish()
            await nemotron.reset()
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let manager else { throw SpeechError.notReady }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum SpeechError: LocalizedError {
    case notReady
    case language(String)
    var errorDescription: String? {
        switch self {
        case .notReady: return "The speech model is still loading."
        case .language(let name): return "Nothing on this Mac can recognise \(name) yet. Pick a voice model that covers it on the Models page."
        }
    }
}

/// NVIDIA Nemotron 3.5 streaming multilingual ASR (Core ML build by FluidInference, OpenMDW-1.1).
/// Its download is gated by FluidInference, so SilentType uses it only when it's already on this Mac.
enum NemotronModel {
    static let id = "nemotron-multilingual"
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FluidAudio/Models/nemotron-multilingual/multilingual/2240ms", isDirectory: true)
    }
    static var isOnThisMac: Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("encoder.mlmodelc").path)
    }
}
