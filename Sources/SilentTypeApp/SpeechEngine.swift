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
    /// An AppleSpeech (macOS 26+), kept untyped so this type builds for older systems.
    private var apple: AnyObject?
    @available(macOS 26, *) private var appleSpeech: AppleSpeech? { apple as? AppleSpeech }
    private var loadedModel: String?
    /// The model actually running (may be Apple's when the chosen Parakeet isn't downloaded).
    private(set) var activeModel: String?
    private var vocabulary: [String] = []

    func prepare(model id: String) async {
        if loadedModel == id, state == .ready { return }
        state = .loading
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
            let apple = AppleSpeech()
            try await apple.prepare()
            await apple.setVocabulary(vocabulary)
            self.apple = apple
            manager = nil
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
        if #available(macOS 26, *) { await appleSpeech?.setVocabulary(vocabulary) }
        guard let manager, loadedModel == "parakeet-tdt-v3" else { return }
        await manager.setCustomVocabulary(vocabulary.prefix(300).map { CustomVocabularyTerm(text: $0) })
    }

    /// 16 kHz mono samples in, text out.
    func transcribe(_ samples: [Float]) async throws -> String {
        guard samples.count >= 16_000 / 4 else { return "" }
        if #available(macOS 26, *), let apple = appleSpeech { return try await apple.transcribe(samples) }
        guard let manager else { throw SpeechError.notReady }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum SpeechError: LocalizedError {
    case notReady
    var errorDescription: String? { "The speech model is still loading." }
}
