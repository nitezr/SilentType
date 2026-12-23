import CoreML
import Foundation

/// FLARE Large, the optional second reader, exported by `tools/model/export_flare.py`. It reads the
/// whole face as well as the mouth, and makes different mistakes from the first reader.
public final class FlareNetwork: LipNetwork, @unchecked Sendable {
    public static let files = ["FlareEncoder.mlmodelc", "FlareDecoder.mlmodelc", "flare-vocab.txt"]

    private let encoder: MLModel
    private let decoder: MLModel
    private let encoderLock = NSLock()
    private let decoderLock = NSLock()
    public let vocabulary: FlareVocabulary

    public init(folder: URL) throws {
        // The same split as CoreMLLipNetwork: 16-bit encoders overflow off the CPU, the decoder doesn't.
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        encoder = try MLModel(contentsOf: try CoreMLLipNetwork.compiled("FlareEncoder", in: folder), configuration: config)
        let decoderConfig = MLModelConfiguration()
        decoderConfig.computeUnits = .cpuAndGPU
        decoder = try MLModel(contentsOf: try CoreMLLipNetwork.compiled("FlareDecoder", in: folder), configuration: decoderConfig)
        vocabulary = try FlareVocabulary(String(contentsOf: folder.appendingPathComponent("flare-vocab.txt"), encoding: .utf8))
    }

    public func encode(_ clip: MouthClip) throws -> EncodedClip {
        let hasFace = try MLMultiArray(shape: [1], dataType: .float32)
        hasFace[0] = clip.face == nil ? 0 : 1
        let features = try MLDictionaryFeatureProvider(dictionary: [
            "lips": try CoreMLLipNetwork.video(clip.pixels, frames: clip.frameCount),
            "face": try CoreMLLipNetwork.video(clip.face ?? clip.pixels, frames: clip.frameCount),
            "hasface": hasFace,
        ])
        let out = try encoderLock.withLock { try encoder.prediction(from: features) }
        guard let memory = out.featureValue(for: "memory")?.multiArrayValue else {
            throw CoreMLLipNetwork.LoadError.missing("encoder outputs")
        }
        return EncodedClip(frames: clip.frameCount, vocab: vocabulary.tokens.count, ctc: [], memory: memory)
    }

    public func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
        try CoreMLLipNetwork.nextToken(after: prefixes, memory: memory, decoder: decoder, lock: decoderLock)
    }
}

/// FLARE's word pieces, from `flare-vocab.txt`: "piece<tab>score" per line, special tokens without a score.
public struct FlareVocabulary: Sendable {
    public let tokens: TokenTable
    public let encoder: PieceEncoder

    public init(_ text: String) throws {
        let lines = text.split(separator: "\n").map { $0.split(separator: "\t") }
        let pieces = lines.map { String($0[0]) }
        guard pieces.count > 3, pieces.last == "<eos>", let unknown = pieces.firstIndex(of: "<unk>") else {
            throw CoreMLLipNetwork.LoadError.missing("flare-vocab.txt")
        }
        tokens = TokenTable(pieces: pieces)
        encoder = PieceEncoder(pieces: pieces, scores: lines.map { $0.count > 1 ? Float($0[1]) ?? PieceScores.unused : PieceScores.unused },
                               unknown: unknown, lowercase: true)
    }
}
