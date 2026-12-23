import CoreML
import Foundation

/// The lip-reading networks exported by `tools/model/export_coreml.py`.
public final class CoreMLLipNetwork: LipNetwork, @unchecked Sendable {
    public enum LoadError: LocalizedError {
        case missing(String)
        case invalidNumbers
        public var errorDescription: String? {
            switch self {
            case .missing(let name): return "The lip-reading model file \(name) is missing from the app."
            case .invalidNumbers: return "The lip-reading model returned invalid numbers."
            }
        }
    }

    private let encoder: MLModel
    private let decoder: MLModel
    // Core ML wants one prediction at a time per model, and live words, a dictation and an accuracy
    // check can overlap. Locking each prediction, not each clip, keeps the wait to milliseconds.
    private let encoderLock = NSLock()
    private let decoderLock = NSLock()
    public let tokens: TokenTable

    /// `folder` holds LipEncoder and LipDecoder (.mlmodelc, or .mlpackage to compile) and vocab.txt.
    /// `personalEncoder`, if given, is a folder holding a LipEncoder tuned to one person's face.
    public init(folder: URL, personalEncoder: URL? = nil) throws {
        let config = MLModelConfiguration()
        // CPU only. The models are stored in 16-bit floats, and on the GPU and Neural Engine the
        // encoder's activations overflow on real mouth video: it then returns noise and the reader
        // falls back to stock phrases ("I don't know"). On the CPU it matches the original model,
        // and a 2-second clip still takes about 60 ms.
        config.computeUnits = .cpuOnly
        encoder = try MLModel(contentsOf: try Self.compiled("LipEncoder", in: personalEncoder ?? folder), configuration: config)
        // The decoder is safe on the GPU (same top token as the CPU) and about twice as fast there.
        let decoderConfig = MLModelConfiguration()
        decoderConfig.computeUnits = .cpuAndGPU
        decoder = try MLModel(contentsOf: try Self.compiled("LipDecoder", in: folder), configuration: decoderConfig)
        let vocab = folder.appendingPathComponent("vocab.txt")
        guard FileManager.default.fileExists(atPath: vocab.path) else { throw LoadError.missing("vocab.txt") }
        tokens = try TokenTable(contentsOf: vocab)
    }

    static func compiled(_ name: String, in folder: URL) throws -> URL {
        let compiled = folder.appendingPathComponent("\(name).mlmodelc")
        if FileManager.default.fileExists(atPath: compiled.path) { return compiled }
        let package = folder.appendingPathComponent("\(name).mlpackage")
        guard FileManager.default.fileExists(atPath: package.path) else { throw LoadError.missing("\(name).mlmodelc") }
        return try MLModel.compileModel(at: package)
    }

    public func encode(_ clip: MouthClip) throws -> EncodedClip {
        let input = try Self.video(clip.pixels, frames: clip.frameCount)
        let features = try MLDictionaryFeatureProvider(dictionary: ["frames": input])
        let out = try encoderLock.withLock { try encoder.prediction(from: features) }
        guard let memory = out.featureValue(for: "memory")?.multiArrayValue,
              let ctc = out.featureValue(for: "ctc")?.multiArrayValue else {
            throw LoadError.missing("encoder outputs")
        }
        let frames = ctc.shape[1].intValue
        let vocab = ctc.shape[2].intValue
        return EncodedClip(frames: frames, vocab: vocab, ctc: Self.floats(ctc), memory: memory)
    }

    public func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
        try Self.nextToken(after: prefixes, memory: memory, decoder: decoder, lock: decoderLock)
    }

    /// One decoder step for a batch of prefixes of the same length.
    static func nextToken(after prefixes: [[Int]], memory: EncodedClip, decoder: MLModel, lock: NSLock) throws -> [[Float]] {
        guard let (rows, vocab) = try decode(prefixes, memory: memory, decoder: decoder, lock: lock) else { return [] }
        return (0..<prefixes.count).map { Array(rows[($0 * vocab)..<(($0 + 1) * vocab)]) }
    }

    /// The decoder's log-probabilities in one flat array, and the size of the vocabulary.
    static func decode(_ prefixes: [[Int]], memory: EncodedClip, decoder: MLModel, lock: NSLock) throws -> ([Float], vocab: Int)? {
        guard let memoryArray = memory.memory as? MLMultiArray, let length = prefixes.first?.count else { return nil }
        let tokens = try MLMultiArray(shape: [NSNumber(value: prefixes.count), NSNumber(value: length)],
                                      dataType: .int32)
        let ptr = tokens.dataPointer.bindMemory(to: Int32.self, capacity: prefixes.count * length)
        for (row, prefix) in prefixes.enumerated() {
            for (col, id) in prefix.enumerated() { ptr[row * length + col] = Int32(id) }
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["tokens": tokens, "memory": memoryArray])
        let out = try lock.withLock { try decoder.prediction(from: features) }
        guard let logp = out.featureValue(for: "logp")?.multiArrayValue, let vocab = logp.shape.last?.intValue else {
            throw LoadError.missing("decoder output")
        }
        let flat = Self.floats(logp)
        // NaN compares false with everything, so it would quietly leave the candidates unranked.
        guard !flat.contains(where: \.isNaN) else { throw LoadError.invalidNumbers }
        return (flat, vocab)
    }

    /// Grey frames as the [1, frames, 1, side, side] array the encoders take.
    static func video(_ pixels: [Float], frames: Int) throws -> MLMultiArray {
        let side = NSNumber(value: MouthClip.side)
        let input = try MLMultiArray(shape: [1, NSNumber(value: frames), 1, side, side], dataType: .float32)
        pixels.withUnsafeBufferPointer { src in
            input.dataPointer.bindMemory(to: Float.self, capacity: pixels.count).update(from: src.baseAddress!, count: pixels.count)
        }
        return input
    }

    /// Copies a multi-array of any float type into a dense Float array, honouring strides.
    static func floats(_ array: MLMultiArray) -> [Float] {
        MLShapedArray<Float>(converting: array).scalars
    }
}

extension LipReader {
    public convenience init(modelFolder: URL) throws {
        let net = try CoreMLLipNetwork(folder: modelFolder)
        self.init(network: net, tokens: net.tokens)
    }
}
