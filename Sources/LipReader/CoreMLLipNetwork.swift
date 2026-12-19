import CoreML
import Foundation

/// The lip-reading networks exported by `tools/model/export_coreml.py`.
public final class CoreMLLipNetwork: LipNetwork, @unchecked Sendable {
    public enum LoadError: LocalizedError {
        case missing(String)
        public var errorDescription: String? {
            switch self {
            case .missing(let name): return "The lip-reading model file \(name) is missing from the app."
            }
        }
    }

    private let encoder: MLModel
    private let decoder: MLModel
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

    private static func compiled(_ name: String, in folder: URL) throws -> URL {
        let compiled = folder.appendingPathComponent("\(name).mlmodelc")
        if FileManager.default.fileExists(atPath: compiled.path) { return compiled }
        let package = folder.appendingPathComponent("\(name).mlpackage")
        guard FileManager.default.fileExists(atPath: package.path) else { throw LoadError.missing("\(name).mlmodelc") }
        return try MLModel.compileModel(at: package)
    }

    public func encode(_ clip: MouthClip) throws -> EncodedClip {
        let side = MouthClip.side
        let input = try MLMultiArray(shape: [1, NSNumber(value: clip.frameCount), 1,
                                             NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
        clip.pixels.withUnsafeBufferPointer { src in
            let dst = input.dataPointer.bindMemory(to: Float.self, capacity: clip.pixels.count)
            dst.update(from: src.baseAddress!, count: clip.pixels.count)
        }
        let out = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["frames": input]))
        guard let memory = out.featureValue(for: "memory")?.multiArrayValue,
              let ctc = out.featureValue(for: "ctc")?.multiArrayValue else {
            throw LoadError.missing("encoder outputs")
        }
        let frames = ctc.shape[1].intValue
        let vocab = ctc.shape[2].intValue
        return EncodedClip(frames: frames, vocab: vocab, ctc: Self.floats(ctc), memory: memory)
    }

    public func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
        guard let memoryArray = memory.memory as? MLMultiArray, let length = prefixes.first?.count else { return [] }
        let tokens = try MLMultiArray(shape: [NSNumber(value: prefixes.count), NSNumber(value: length)],
                                      dataType: .int32)
        let ptr = tokens.dataPointer.bindMemory(to: Int32.self, capacity: prefixes.count * length)
        for (row, prefix) in prefixes.enumerated() {
            for (col, id) in prefix.enumerated() { ptr[row * length + col] = Int32(id) }
        }
        let out = try decoder.prediction(from: MLDictionaryFeatureProvider(
            dictionary: ["tokens": tokens, "memory": memoryArray]))
        guard let logp = out.featureValue(for: "logp")?.multiArrayValue else { throw LoadError.missing("decoder output") }
        let vocab = logp.shape[1].intValue
        let flat = Self.floats(logp)
        return (0..<prefixes.count).map { Array(flat[($0 * vocab)..<(($0 + 1) * vocab)]) }
    }

    /// Copies a multi-array of any float type into a dense Float array, honouring strides.
    static func floats(_ array: MLMultiArray) -> [Float] {
        MLShapedArray<Float>(converting: array).scalars
    }
}

/// Lip reading end to end: clip in, ranked readings out.
public final class LipReader: @unchecked Sendable {
    public let network: LipNetwork
    public let tokens: TokenTable
    public var options = BeamSearch.Options()

    public init(network: LipNetwork, tokens: TokenTable) {
        self.network = network
        self.tokens = tokens
    }

    public convenience init(modelFolder: URL) throws {
        let net = try CoreMLLipNetwork(folder: modelFolder)
        self.init(network: net, tokens: net.tokens)
    }

    /// Best reading first; empty if the clip is too short or nothing could be read.
    public func read(_ clip: MouthClip) throws -> [BeamSearch.Result] {
        guard clip.frameCount >= 8 else { return [] }
        let encoded = try network.encode(clip)
        return try BeamSearch(network: network, tokens: tokens, options: options).run(encoded)
    }
}
