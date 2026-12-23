import AVFoundation
import Foundation
import SilentKit
import Speech

/// Apple's built-in speech recognition (SpeechTranscriber, macOS 26+). Nothing ships with
/// SilentType: macOS keeps the English speech model itself, shared with every app, so this works
/// straight after install. It is the default until you download a Parakeet model.
@available(macOS 26, *)
actor AppleSpeech {
    enum Failure: LocalizedError {
        case unsupported(String), noFormat
        var errorDescription: String? {
            switch self {
            case .unsupported(let name): return "macOS can't recognise \(name) on this Mac. Pick a voice model that covers it on the Models page."
            case .noFormat: return "Apple speech recognition couldn't read the microphone audio."
            }
        }
    }

    /// SpeechTranscriber is Apple's newest model but covers fewer languages; DictationTranscriber
    /// (the engine behind macOS dictation) covers more, such as Hindi.
    private enum Kind { case speech, dictation }

    private var locale: Locale
    private let languageName: String
    private var kind: Kind = .speech
    private var format: AVAudioFormat?
    private var contextualStrings: [String] = []

    init(language: String = Languages.english) {
        locale = Locale(identifier: language)
        languageName = Languages.name(language)
    }

    /// True when macOS can recognise this language with one of its two speech engines.
    static func supports(_ language: String) async -> Bool {
        let l = Locale(identifier: language)
        if await SpeechTranscriber.supportedLocale(equivalentTo: l) != nil { return true }
        return await DictationTranscriber.supportedLocale(equivalentTo: l) != nil
    }

    /// True when macOS already has its speech model for the language, so using it downloads nothing.
    static func isInstalled(_ language: String) async -> Bool {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return false }
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    /// Makes sure macOS has its speech model for the language. macOS manages that model itself;
    /// when it isn't on this Mac yet, macOS fetches it once (as it does for its own dictation).
    func prepare() async throws {
        if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            locale = supported
            kind = .speech
        } else if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            locale = supported
            kind = .dictation
        } else {
            throw Failure.unsupported(languageName)
        }
        let module = makeModule()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        guard format != nil else { throw Failure.noFormat }
    }

    func setVocabulary(_ words: [String]) { contextualStrings = Array(words.prefix(100)) }

    /// 16 kHz mono samples in, text out.
    func transcribe(_ samples: [Float]) async throws -> String {
        guard let format else { throw Failure.noFormat }
        let module = makeModule()
        let analyzer = SpeechAnalyzer(modules: [module])
        if !contextualStrings.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = contextualStrings
            try? await analyzer.setContext(context)
        }
        let buffer = try Self.buffer(samples, as: format)
        let collector = Task { () -> String in
            var text = ""
            if let t = module as? SpeechTranscriber {
                for try await result in t.results where result.isFinal { text += String(result.text.characters) }
            } else if let t = module as? DictationTranscriber {
                for try await result in t.results where result.isFinal { text += String(result.text.characters) }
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

    private func makeModule() -> any SpeechModule {
        switch kind {
        case .speech: return SpeechTranscriber(locale: locale, preset: .transcription)
        case .dictation: return DictationTranscriber(locale: locale, preset: .longDictation)
        }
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
