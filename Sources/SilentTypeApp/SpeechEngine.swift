import FluidAudio
import Foundation
import SilentKit

/// On-device speech recognition with NVIDIA Parakeet, running on the Neural Engine.
/// The model downloads once; after that it works with no network at all.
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
    private var loadedModel: String?
    private var vocabulary: [String] = []

    func prepare(model id: String) async {
        if loadedModel == id, state == .ready { return }
        state = .downloading
        do {
            let version: AsrModelVersion
            switch id {
            case "parakeet-tdt-v2": version = .v2
            case "parakeet-ultra": version = .ultra
            default: version = .v3
            }
            let models = try await AsrModels.downloadAndLoad(version: version)
            state = .loading
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            // Warm up so the first real dictation is fast.
            var warm = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            _ = try? await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &warm)
            self.manager = manager
            loadedModel = id
            state = .ready
            if !vocabulary.isEmpty { await applyVocabulary() }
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
        guard let manager, loadedModel == "parakeet-tdt-v3" else { return }
        await manager.setCustomVocabulary(vocabulary.prefix(300).map { CustomVocabularyTerm(text: $0) })
    }

    /// 16 kHz mono samples in, text out.
    func transcribe(_ samples: [Float]) async throws -> String {
        guard let manager else { throw SpeechError.notReady }
        guard samples.count >= 16_000 / 4 else { return "" }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum SpeechError: LocalizedError {
    case notReady
    var errorDescription: String? { "The speech model is still loading." }
}
