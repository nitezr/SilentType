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
        // CPU only. 16-bit encoders overflow off the CPU, and the decoder is no
        // faster on the GPU (checked on an M5).
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        encoder = try MLModel(contentsOf: try CoreMLLipNetwork.compiled("FlareEncoder", in: folder), configuration: config)
        decoder = try MLModel(contentsOf: try CoreMLLipNetwork.compiled("FlareDecoder", in: folder), configuration: config)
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

    /// The decoder gives scores after every token. The last ones are for the next token.
    public func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
        guard let (flat, vocab) = try CoreMLLipNetwork.decode(prefixes, memory: memory, decoder: decoder, lock: decoderLock) else { return [] }
        let length = prefixes[0].count
        return prefixes.indices.map { row in
            let start = (row * length + length - 1) * vocab
            return Array(flat[start..<(start + vocab)])
        }
    }

    public func score(sentences: [[Int]], memory: EncodedClip) throws -> [Float] {
        try stride(from: 0, to: sentences.count, by: Self.largestBatch).flatMap { start -> [Float] in
            let batch = sentences[start..<min(start + Self.largestBatch, sentences.count)]
            let length = (batch.map(\.count).max() ?? 1) - 1
            // Filling up short sentences is safe: no token sees the ones after it.
            let inputs = batch.map { s in Array(s.dropLast()) + [Int](repeating: s[0], count: length + 1 - s.count) }
            guard length > 0, let (flat, vocab) = try CoreMLLipNetwork.decode(inputs, memory: memory, decoder: decoder, lock: decoderLock) else {
                return batch.map { _ in 0 }
            }
            return batch.enumerated().map { row, s in
                (1..<s.count).reduce(Float(0)) { $0 + flat[(row * length + $1 - 1) * vocab + s[$1]] }
            }
        }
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
