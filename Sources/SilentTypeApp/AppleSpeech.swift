import AVFoundation
import Foundation
import Speech

/// Apple's built-in speech recognition (SpeechTranscriber, macOS 26+). Nothing ships with
/// SilentType: macOS keeps the English speech model itself, shared with every app, so this works
/// straight after install. It is the default until you download a Parakeet model.
@available(macOS 26, *)
actor AppleSpeech {
    enum Failure: LocalizedError {
        case unsupported, noFormat
        var errorDescription: String? {
            switch self {
            case .unsupported: return "Apple speech recognition isn't available for English on this Mac."
            case .noFormat: return "Apple speech recognition couldn't read the microphone audio."
            }
        }
    }

    private var locale = Locale(identifier: "en-US")
    private var format: AVAudioFormat?
    private var contextualStrings: [String] = []

    /// Makes sure macOS has its English speech model. macOS manages that model itself; when it
    /// isn't on this Mac yet, macOS fetches it once (as it does for its own dictation).
    func prepare() async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw Failure.unsupported }
        locale = supported
        let transcriber = makeTranscriber()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        guard format != nil else { throw Failure.noFormat }
    }

    func setVocabulary(_ words: [String]) { contextualStrings = Array(words.prefix(100)) }

    /// 16 kHz mono samples in, text out.
    func transcribe(_ samples: [Float]) async throws -> String {
        guard let format else { throw Failure.noFormat }
        let transcriber = makeTranscriber()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !contextualStrings.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = contextualStrings
            try? await analyzer.setContext(context)
        }
        let buffer = try Self.buffer(samples, as: format)
        let collector = Task { () -> String in
            var text = ""
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
            return text
        }
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        input.yield(AnalyzerInput(buffer: buffer))
        input.finish()
        try await analyzer.start(inputSequence: stream)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, preset: .transcription)
    }

    /// Converts 16 kHz mono Float samples to the analyzer's preferred format.
    static func buffer(_ samples: [Float], as target: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw Failure.noFormat }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        if source == target { return input }
        guard let converter = AVAudioConverter(from: source, to: target) else { throw Failure.noFormat }
        let capacity = AVAudioFrameCount(Double(samples.count) * target.sampleRate / 16_000) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { throw Failure.noFormat }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        if let error { throw error }
        return output
    }
}
