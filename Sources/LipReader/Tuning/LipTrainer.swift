import Accelerate
import CoreML
import Foundation
import Metal
import MetalPerformanceShadersGraph

/// Tunes the lip encoder to one person's face, on this Mac's GPU.
///
/// The network is the one the app already uses. Only a small add-on (LoRA) on each encoder layer's
/// attention is trained; everything else stays frozen. The result is merged into a copy of the
/// encoder that Core ML loads like the original.
public final class LipTrainer {
    public enum Problem: LocalizedError {
        case noGPU
        case tooLong
        case diverged
        case memory
        public var errorDescription: String? {
            switch self {
            case .noGPU: return "This Mac's graphics chip can't be used for tuning."
            case .tooLong: return "A dictation is too long to learn from."
            case .diverged: return "Tuning didn't settle, so nothing was changed."
            case .memory: return "Tuning stopped because it needed too much memory. Nothing was changed."
            }
        }
    }

    public struct Options: Sendable {
        public var rank = 4
        public var alpha: Float = 16
        public var learningRate: Float = 3e-4
        public var weightDecay: Float = 0.01
        public var clipNorm: Float = 50
        public init() {}
    }

    /// One dictation, ready to learn from: what the visual front-end saw, and the word pieces said.
    public struct Sample: Sendable {
        public let features: [Float]
        public let frames: Int
        public let tokens: [Int]

        public init(features: [Float], frames: Int, tokens: [Int]) {
            self.features = features
            self.frames = frames
            self.tokens = tokens
        }

        /// The same dictation with a few frames hidden, so the model can't lean on any one moment.
        public func blinking<R: RandomNumberGenerator>(using random: inout R) -> Sample {
            guard frames > 20 else { return self }
            let start = Int.random(in: 0..<(frames - 8), using: &random)
            let length = Int.random(in: 2...8, using: &random)
            var hidden = features
            for i in (start * LipTrainer.featureWidth)..<((start + length) * LipTrainer.featureWidth) { hidden[i] = 0 }
            return Sample(features: hidden, frames: frames, tokens: tokens)
        }
    }

    static let maxFrames = 512
    private static let smallMac = ProcessInfo.processInfo.physicalMemory < 12 << 30
    /// The longest dictation learned from. Long ones take the most memory, so a Mac with 8 GB leaves
    /// out those over about 10 seconds.
    static var longest: Int { smallMac ? 256 : maxFrames }
    /// Tuning stops, changing nothing, if the app ever uses more than this.
    static var memoryLimit: Int { smallMac ? 4 << 30 : 6 << 30 }
    static let maxTokens = 95
    /// Frames the visual front-end reads at once, and how many at each end are only context.
    private static let window = 64, windowEdge = 2
    private static let width = 768, heads = 12
    fileprivate static let featureWidth = 512
    private static let encoderLayers = 12, decoderLayers = 6
    private static let smoothing: Float = 0.1

    private let options: Options
    private let queue: MTLCommandQueue
    private let device: MPSGraphDevice
    private let encoder: LipWeights
    private let decoder: LipWeights
    private let encoderURL: URL
    private let vocab: Int
    private var embedding: [Float]
    private var decoderPositions: [Float]
    private var encoderPositions: [Float]

    /// Frozen weights on the GPU, shared by every graph.
    private var buffers: [String: MPSGraphTensorData] = [:]
    private var trainGraphs: [String: TrainGraph] = [:]
    private var frontGraph: FrontGraph?

    /// The add-on being trained: `<layer>_<q|v>_<a|b>`.
    private var adapter: [String: Parameter] = [:]
    private var steps = 0

    private struct Parameter {
        var shape: [Int]
        var values: [Float]
        var m: [Float]
        var v: [Float]
    }

    /// `folder` holds the general LipEncoder.mlmodelc and LipDecoder.mlmodelc.
    public init(folder: URL, options: Options = Options()) throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else { throw Problem.noGPU }
        self.options = options
        self.queue = queue
        device = MPSGraphDevice(mtlDevice: gpu)
        encoderURL = folder.appendingPathComponent("LipEncoder.mlmodelc")
        encoder = try LipWeights(model: encoderURL)
        decoder = try LipWeights(model: folder.appendingPathComponent("LipDecoder.mlmodelc"))
        embedding = try decoder.floats("decoder_embed_0_weight")
        vocab = embedding.count / Self.width
        decoderPositions = try decoder.floats("decoder_embed_1_pe")
        encoderPositions = try encoder.floats("encoder_embed_0_pe")
        reset()
    }

    /// Forgets everything learned and starts again from the general model.
    public func reset(seed: UInt64 = 0) {
        var random = SeededRandom(seed: seed)
        let r = options.rank, d = Self.width
        adapter = [:]
        steps = 0
        for layer in 0..<Self.encoderLayers {
            for part in ["q", "v"] {
                let a = (0..<(d * r)).map { _ in random.gaussian() / Float(d).squareRoot() }
                adapter["\(layer)_\(part)_a"] = Parameter(shape: [d, r], values: a, m: [Float](repeating: 0, count: d * r), v: [Float](repeating: 0, count: d * r))
                let zero = [Float](repeating: 0, count: r * d)
                adapter["\(layer)_\(part)_b"] = Parameter(shape: [r, d], values: zero, m: zero, v: zero)
            }
        }
    }

    // MARK: Learning

    /// Runs the frozen visual front-end once, so training never repeats it.
    public func sample(_ clip: MouthClip, tokens: [Int]) throws -> Sample {
        guard clip.frameCount <= Self.longest, !tokens.isEmpty, tokens.count <= Self.maxTokens else { throw Problem.tooLong }
        let graph = try frontGraph ?? makeFrontGraph(frames: Self.window)
        frontGraph = graph
        let picture = MouthClip.side * MouthClip.side, edge = Self.windowEdge, width = Self.featureWidth
        var features: [Float] = []
        features.reserveCapacity(clip.frameCount * width)
        // A frame's features depend on the two frames either side of it, so the clip is read in
        // overlapping windows. Memory stays the same however long the clip is.
        for start in stride(from: 0, to: clip.frameCount, by: Self.window - 2 * edge) {
            autoreleasepool {
                var pixels = [Float](repeating: 0, count: Self.window * picture)
                let first = max(0, start - edge), last = min(clip.frameCount, start - edge + Self.window)
                let offset = (first - (start - edge)) * picture
                pixels.replaceSubrange(offset..<(offset + (last - first) * picture), with: clip.pixels[(first * picture)..<(last * picture)])
                var feeds = graph.weights
                feeds[graph.input] = data(pixels, [Self.window, 1, MouthClip.side, MouthClip.side])
                let out = graph.graph.run(with: queue, feeds: feeds, targetTensors: [graph.output], targetOperations: nil)
                let all = read(out[graph.output]!, count: Self.window * width)
                let count = min(Self.window - 2 * edge, clip.frameCount - start)
                features += all[(edge * width)..<((edge + count) * width)]
            }
        }
        return Sample(features: features, frames: clip.frameCount, tokens: tokens)
    }

    /// Frees the visual front-end once every clip has been through it.
    public func finishSampling() {
        frontGraph = nil
        buffers = buffers.filter { !$0.key.hasPrefix("frontend_") }
    }

    /// One learning step on one dictation. Returns its loss before the step.
    @discardableResult
    public func learn(_ sample: Sample) throws -> Float {
        guard Self.memoryInUse < Self.memoryLimit else { throw Problem.memory }
        let graph = try trainGraph(for: sample)
        var gradients: [String: [Float]] = [:]
        let loss: Float = autoreleasepool {
            let names = graph.gradients.keys.sorted()
            let out = graph.graph.run(with: queue, feeds: feeds(graph, sample), targetTensors: [graph.loss] + names.map { graph.gradients[$0]! }, targetOperations: nil)
            for name in names { gradients[name] = read(out[graph.gradients[name]!]!, count: adapter[name]!.values.count) }
            return read(out[graph.loss]!, count: 1)[0]
        }
        guard loss.isFinite else { throw Problem.diverged }
        update(gradients)
        return loss
    }

    /// The loss on a dictation, without learning from it.
    public func loss(_ sample: Sample) throws -> Float {
        let graph = try trainGraph(for: sample)
        return autoreleasepool {
            let out = graph.graph.run(with: queue, feeds: feeds(graph, sample), targetTensors: [graph.loss], targetOperations: nil)
            return read(out[graph.loss]!, count: 1)[0]
        }
    }

    /// The encoder's output for a dictation, to check it against Core ML's.
    func memory(_ sample: Sample) throws -> [Float] {
        let graph = try trainGraph(for: sample)
        return autoreleasepool {
            let out = graph.graph.run(with: queue, feeds: feeds(graph, sample), targetTensors: [graph.memory], targetOperations: nil)
            return Array(read(out[graph.memory]!, count: graph.frames * Self.width).prefix(sample.frames * Self.width))
        }
    }

    /// How far this network's output is from Core ML's for the same clip: 0 is identical, 1 is unrelated.
    public func difference(_ sample: Sample, _ clip: MouthClip, _ network: CoreMLLipNetwork) throws -> Float {
        guard let other = try network.encode(clip).memory as? MLMultiArray else { return .infinity }
        let mine = try memory(sample)
        guard other.count == mine.count else { return .infinity }
        let theirs = (0..<other.count).map { other[$0].floatValue }
        return (vDSP.sumOfSquares(vDSP.subtract(mine, theirs)) / vDSP.sumOfSquares(theirs)).squareRoot()
    }

    /// Writes a copy of the general encoder with what was learned merged in.
    public func save(to destination: URL) throws {
        var changes: [String: [Float]] = [:]
        let r = options.rank, d = Self.width
        for layer in 0..<Self.encoderLayers {
            for part in ["q", "v"] {
                let name = "encoder_encoders_\(layer)_self_attn_linear_\(part)_weight"
                guard let a = adapter["\(layer)_\(part)_a"]?.values, let b = adapter["\(layer)_\(part)_b"]?.values else { continue }
                // Stored weights are [output, input]; the add-on is input → rank → output.
                var delta = [Float](repeating: 0, count: d * d), turned = delta
                vDSP_mmul(a, 1, b, 1, &delta, 1, vDSP_Length(d), vDSP_Length(d), vDSP_Length(r))
                vDSP_mtrans(delta, 1, &turned, 1, vDSP_Length(d), vDSP_Length(d))
                changes[name] = vDSP.add(multiplication: (turned, options.alpha / Float(r)), try encoder.floats(name))
            }
        }
        try LipWeights.write(copyOf: encoderURL, to: destination, replacing: changes)
    }

    /// AdamW with a cap on the overall gradient size.
    private func update(_ gradients: [String: [Float]]) {
        steps += 1
        let norm = gradients.values.reduce(Float(0)) { $0 + vDSP.sumOfSquares($1) }.squareRoot()
        guard norm.isFinite else { return }
        let shrink = min(1, options.clipNorm / (norm + 1e-6))
        let b1: Float = 0.9, b2: Float = 0.999, lr = options.learningRate
        let c1 = 1 - pow(b1, Float(steps)), c2 = 1 - pow(b2, Float(steps))
        for (name, gradient) in gradients {
            guard var p = adapter.removeValue(forKey: name) else { continue }
            for i in p.values.indices {
                let g = gradient[i] * shrink
                p.m[i] = b1 * p.m[i] + (1 - b1) * g
                p.v[i] = b2 * p.v[i] + (1 - b2) * g * g
                p.values[i] -= lr * (options.weightDecay * p.values[i] + (p.m[i] / c1) / ((p.v[i] / c2).squareRoot() + 1e-8))
            }
            adapter[name] = p
        }
    }

    /// Frees the working memory of every graph. The next step makes the one it needs again.
    public func forgetGraphs() { trainGraphs = [:] }

    /// The memory this app is using now, in bytes, counted the way Activity Monitor does.
    public static var memoryInUse: Int { Int(vmInfo.phys_footprint) }
    /// The most it has used since it was opened.
    public static var memoryPeak: Int { Int(vmInfo.ledger_phys_footprint_peak) }

    private static var vmInfo: task_vm_info_data_t {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return info
    }

    // MARK: Graphs

    private struct TrainGraph {
        let graph: MPSGraph
        let frames: Int, tokens: Int
        let weights: [MPSGraphTensor: MPSGraphTensorData]
        let features, frameMask, positions, prefix, targets, targetMask: MPSGraphTensor
        let adapter: [String: MPSGraphTensor]
        let memory, loss: MPSGraphTensor
        let gradients: [String: MPSGraphTensor]
    }

    private struct FrontGraph {
        let graph: MPSGraph
        let weights: [MPSGraphTensor: MPSGraphTensorData]
        let input, output: MPSGraphTensor
    }

    /// Lengths are rounded up to a few sizes. Each size keeps its own working memory on the GPU, so
    /// there are only three.
    private static func bucket(_ n: Int, in sizes: [Int]) -> Int { sizes.first { $0 >= n } ?? sizes.last! }

    private func trainGraph(for sample: Sample) throws -> TrainGraph {
        let frames = Self.bucket(sample.frames, in: [128, 256, 512])
        let tokens = Self.maxTokens + 1
        let key = "\(frames)x\(tokens)"
        if let made = trainGraphs[key] { return made }
        let made = try makeTrainGraph(frames: frames, tokens: tokens)
        trainGraphs[key] = made
        return made
    }

    private func feeds(_ g: TrainGraph, _ s: Sample) -> [MPSGraphTensor: MPSGraphTensorData] {
        let d = Self.width
        var feeds = g.weights
        feeds[g.features] = data(s.features + [Float](repeating: 0, count: (g.frames - s.frames) * Self.featureWidth), [g.frames, Self.featureWidth])
        feeds[g.frameMask] = data((0..<g.frames).map { $0 < s.frames ? 1 : 0 }, [g.frames, 1])
        // Relative positions from g.frames-1 down to -(g.frames-1); position 0 is the table's middle row.
        let middle = encoderPositions.count / d / 2
        feeds[g.positions] = data(Array(encoderPositions[((middle - g.frames + 1) * d)..<((middle + g.frames) * d)]), [2 * g.frames - 1, d])

        let eos = vocab - 1
        let input = [eos] + s.tokens, target = s.tokens + [eos]
        var prefix = [Float](repeating: 0, count: g.tokens * d)
        let scale = Float(d).squareRoot()
        for (i, id) in input.enumerated() {
            for k in 0..<d { prefix[i * d + k] = embedding[id * d + k] * scale + decoderPositions[i * d + k] }
        }
        feeds[g.prefix] = data(prefix, [g.tokens, d])
        feeds[g.targets] = data(ids: (0..<g.tokens).map { Int32($0 < target.count ? target[$0] : 0) })
        feeds[g.targetMask] = data((0..<g.tokens).map { $0 < target.count ? 1 : 0 }, [g.tokens])
        for (name, tensor) in g.adapter { feeds[tensor] = data(adapter[name]!.values, adapter[name]!.shape) }
        return feeds
    }

    private func makeFrontGraph(frames: Int) throws -> FrontGraph {
        let b = Builder(self)
        let g = b.graph, side = NSNumber(value: MouthClip.side), t = NSNumber(value: frames)
        let input = g.placeholder(shape: [t, 1, side, side], dataType: .float32, name: "frames")
        let conv3 = MPSGraphConvolution3DOpDescriptor(
            strideInX: 2, strideInY: 2, strideInZ: 1, dilationRateInX: 1, dilationRateInY: 1, dilationRateInZ: 1, groups: 1,
            paddingLeft: 3, paddingRight: 3, paddingTop: 3, paddingBottom: 3, paddingFront: 2, paddingBack: 2,
            paddingStyle: .explicit, dataLayout: .NCDHW, weightsLayout: .OIDHW)!
        var x = g.reshape(input, shape: [1, 1, t, side, side], name: nil)
        x = g.convolution3D(x, weights: try b.weight(encoder, "frontend_0_weight"), descriptor: conv3, name: nil)
        x = g.transposeTensor(g.reshape(x, shape: [64, t, 44, 44], name: nil), dimension: 0, withDimension: 1, name: nil)
        x = b.swish(g.addition(x, g.reshape(try b.weight(encoder, "frontend_0_bias"), shape: [1, 64, 1, 1], name: nil), name: nil))
        let pool = MPSGraphPooling2DOpDescriptor(kernelWidth: 3, kernelHeight: 3, strideInX: 2, strideInY: 2, dilationRateInX: 1, dilationRateInY: 1,
                                                 paddingLeft: 1, paddingRight: 1, paddingTop: 1, paddingBottom: 1, paddingStyle: .explicit, dataLayout: .NCHW)!
        x = g.maxPooling2D(withSourceTensor: x, descriptor: pool, name: nil)

        // ResNet-18: four stages of two blocks. The first block of stages 2–4 halves the picture and
        // has a 1×1 shortcut, stored after its two convolutions.
        var next = 1
        func conv(_ x: MPSGraphTensor, kernel: Int, stride: Int) throws -> MPSGraphTensor {
            let pad = kernel / 2
            let d = MPSGraphConvolution2DOpDescriptor(strideInX: stride, strideInY: stride, dilationRateInX: 1, dilationRateInY: 1, groups: 1,
                                                      paddingLeft: pad, paddingRight: pad, paddingTop: pad, paddingBottom: pad,
                                                      paddingStyle: .explicit, dataLayout: .NCHW, weightsLayout: .OIHW)!
            let w = try b.weight(encoder, "frontend_\(next)_weight"), bias = try b.weight(encoder, "frontend_\(next)_bias")
            next += 1
            return g.addition(g.convolution2D(x, weights: w, descriptor: d, name: nil), g.reshape(bias, shape: [1, -1, 1, 1], name: nil), name: nil)
        }
        for stage in 0..<4 {
            for block in 0..<2 {
                let halves = stage > 0 && block == 0
                let y = try conv(b.swish(conv(x, kernel: 3, stride: halves ? 2 : 1)), kernel: 3, stride: 1)
                let shortcut = halves ? try conv(x, kernel: 1, stride: 2) : x
                x = b.swish(g.addition(y, shortcut, name: nil))
            }
        }
        let output = g.reshape(g.mean(of: x, axes: [2, 3], name: nil), shape: [t, NSNumber(value: Self.featureWidth)], name: nil)
        return FrontGraph(graph: g, weights: b.feeds, input: input, output: output)
    }

    private func makeTrainGraph(frames: Int, tokens: Int) throws -> TrainGraph {
        let b = Builder(self)
        let g = b.graph
        let d = NSNumber(value: Self.width), t = NSNumber(value: frames), l = NSNumber(value: tokens)
        let features = g.placeholder(shape: [t, NSNumber(value: Self.featureWidth)], dataType: .float32, name: "features")
        let frameMask = g.placeholder(shape: [t, 1], dataType: .float32, name: "frameMask")
        let positions = g.placeholder(shape: [NSNumber(value: 2 * frames - 1), d], dataType: .float32, name: "positions")
        let prefix = g.placeholder(shape: [l, d], dataType: .float32, name: "prefix")
        let targets = g.placeholder(shape: [l], dataType: .int32, name: "targets")
        let targetMask = g.placeholder(shape: [l], dataType: .float32, name: "targetMask")
        var lora: [String: MPSGraphTensor] = [:]
        for (name, p) in adapter {
            lora[name] = g.placeholder(shape: p.shape.map { NSNumber(value: $0) }, dataType: .float32, name: name)
        }

        // Padding frames are hidden from attention with a large negative score.
        let hidden = g.multiplication(g.subtraction(b.number(1), frameMask, name: nil), b.number(-1e9), name: nil)
        let hiddenKeys = g.reshape(hidden, shape: [1, 1, t], name: nil)

        // Encoder: 12 conformer layers.
        var x = g.multiplication(try b.linear(encoder, "proj", features), b.number(Double(Self.width).squareRoot()), name: nil)
        for i in 0..<Self.encoderLayers {
            let p = "encoder_encoders_\(i)_"
            func feedForward(_ x: MPSGraphTensor, _ norm: String, _ part: String) throws -> MPSGraphTensor {
                let h = g.reLU(with: try b.linear(encoder, p + part + "_w_1", b.norm(encoder, p + norm, x)), name: nil)
                return g.addition(x, g.multiplication(try b.linear(encoder, p + part + "_w_2", h), b.number(0.5), name: nil), name: nil)
            }
            func tuned(_ part: String, _ x: MPSGraphTensor) throws -> MPSGraphTensor {
                let extra = g.matrixMultiplication(primary: g.matrixMultiplication(primary: x, secondary: lora["\(i)_\(part)_a"]!, name: nil),
                                                   secondary: lora["\(i)_\(part)_b"]!, name: nil)
                return g.addition(try b.linear(encoder, p + "self_attn_linear_" + part, x),
                                  g.multiplication(extra, b.number(Double(options.alpha) / Double(options.rank)), name: nil), name: nil)
            }
            x = try feedForward(x, "norm_ff_macaron", "feed_forward_macaron")

            let n = try b.norm(encoder, p + "norm_mha", x)
            let q = try tuned("q", n)
            let k = b.split(try b.linear(encoder, p + "self_attn_linear_k", n), frames)
            let v = b.split(try tuned("v", n), frames)
            let pos = b.split(try b.linear(encoder, p + "self_attn_linear_pos", positions, bias: false), 2 * frames - 1)
            let u = g.reshape(try b.weight(encoder, p + "self_attn_pos_bias_u"), shape: [1, d], name: nil)
            let w = g.reshape(try b.weight(encoder, p + "self_attn_pos_bias_v"), shape: [1, d], name: nil)
            let content = b.times(b.split(g.addition(q, u, name: nil), frames), k)
            let place = b.shift(b.times(b.split(g.addition(q, w, name: nil), frames), pos), frames)
            let attended = b.attend(g.addition(content, place, name: nil), v, hide: hiddenKeys, length: frames)
            x = g.addition(x, try b.linear(encoder, p + "self_attn_linear_out", attended), name: nil)

            // Convolution module: 1×1, gate, 31-frame depthwise, 1×1.
            let wide = try b.linear(encoder, p + "conv_module_pointwise_cov1", b.norm(encoder, p + "norm_conv", x))
            let open = g.sliceTensor(wide, dimension: 1, start: 0, length: Self.width, name: nil)
            let gate = g.sliceTensor(wide, dimension: 1, start: Self.width, length: Self.width, name: nil)
            let gated = g.multiplication(g.multiplication(open, g.sigmoid(with: gate, name: nil), name: nil), frameMask, name: nil)
            let depthwise = MPSGraphConvolution2DOpDescriptor(strideInX: 1, strideInY: 1, dilationRateInX: 1, dilationRateInY: 1, groups: Self.width,
                                                              paddingLeft: 15, paddingRight: 15, paddingTop: 0, paddingBottom: 0,
                                                              paddingStyle: .explicit, dataLayout: .NCHW, weightsLayout: .OIHW)!
            let columns = g.reshape(g.transposeTensor(gated, dimension: 0, withDimension: 1, name: nil), shape: [1, d, 1, t], name: nil)
            let kernel = g.reshape(try b.weight(encoder, p + "depthwise_weight"), shape: [d, 1, 1, 31], name: nil)
            var c = g.convolution2D(columns, weights: kernel, descriptor: depthwise, name: nil)
            c = g.transposeTensor(g.reshape(c, shape: [d, t], name: nil), dimension: 0, withDimension: 1, name: nil)
            c = b.swish(g.addition(c, try b.weight(encoder, p + "depthwise_bias"), name: nil))
            x = g.addition(x, try b.linear(encoder, p + "conv_module_pointwise_cov2", c), name: nil)

            x = try feedForward(x, "norm_ff", "feed_forward")
            x = try b.norm(encoder, p + "norm_final", x)
        }
        let memory = try b.norm(encoder, "encoder_after_norm", x)

        // Decoder: 6 transformer layers, frozen, reading the encoder's output.
        let later = (0..<tokens).flatMap { i in (0..<tokens).map { j in Float(j > i ? -1e9 : 0) } }
        let hiddenLater = g.constant(Data(bytes: later, count: later.count * 4), shape: [1, l, l], dataType: .float32)
        var y = prefix
        for i in 0..<Self.decoderLayers {
            let p = "decoder_decoders_\(i)_"
            func attention(_ part: String, _ query: MPSGraphTensor, _ source: MPSGraphTensor, _ length: Int, hide: MPSGraphTensor) throws -> MPSGraphTensor {
                let q = b.split(try b.linear(decoder, p + part + "_linear_q", query), tokens)
                let k = b.split(try b.linear(decoder, p + part + "_linear_k", source), length)
                let v = b.split(try b.linear(decoder, p + part + "_linear_v", source), length)
                return try b.linear(decoder, p + part + "_linear_out", b.attend(b.times(q, k), v, hide: hide, length: tokens))
            }
            let own = try b.norm(decoder, p + "norm1", y)
            y = g.addition(y, try attention("self_attn", own, own, tokens, hide: hiddenLater), name: nil)
            y = g.addition(y, try attention("src_attn", b.norm(decoder, p + "norm2", y), memory, frames, hide: hiddenKeys), name: nil)
            let h = g.reLU(with: try b.linear(decoder, p + "feed_forward_w_1", b.norm(decoder, p + "norm3", y)), name: nil)
            y = g.addition(y, try b.linear(decoder, p + "feed_forward_w_2", h), name: nil)
        }
        let logits = try b.linear(decoder, "decoder_output_layer", b.norm(decoder, "decoder_after_norm", y))

        // Cross-entropy with label smoothing, summed over the sentence. Padding rows are flattened to
        // zero, which stops their gradient and leaves each a fixed cost of log(vocab), taken off after.
        let share = Double(Self.smoothing) / Double(vocab - 1)
        let labels = g.oneHot(withIndicesTensor: targets, depth: vocab, axis: 1, dataType: .float32,
                              onValue: 1 - Double(Self.smoothing), offValue: share, name: nil)
        let real = g.reshape(targetMask, shape: [l, 1], name: nil)
        let total = g.softMaxCrossEntropy(g.multiplication(logits, real, name: nil), labels: labels, axis: 1, reuctionType: .sum, name: nil)
        let padding = g.multiplication(g.reductionSum(with: g.subtraction(b.number(1), targetMask, name: nil), axis: 0, name: nil),
                                       b.number(log(Double(vocab))), name: nil)
        let loss = g.subtraction(total, padding, name: nil)

        let wanted = lora.keys.sorted()
        let found = g.gradients(of: loss, with: wanted.map { lora[$0]! }, name: nil)
        let gradients = Dictionary(uniqueKeysWithValues: wanted.compactMap { name in found[lora[name]!].map { (name, $0) } })
        return TrainGraph(graph: g, frames: frames, tokens: tokens, weights: b.feeds, features: features, frameMask: frameMask, positions: positions,
                          prefix: prefix, targets: targets, targetMask: targetMask, adapter: lora, memory: memory, loss: loss, gradients: gradients)
    }

    /// Small pieces shared by the graphs. Weights become inputs fed from shared GPU buffers.
    private final class Builder {
        let graph = MPSGraph()
        private(set) var feeds: [MPSGraphTensor: MPSGraphTensorData] = [:]
        private var made: [String: MPSGraphTensor] = [:]
        private unowned let trainer: LipTrainer

        init(_ trainer: LipTrainer) { self.trainer = trainer }

        func weight(_ source: LipWeights, _ name: String, turned: Bool = false) throws -> MPSGraphTensor {
            if let t = made[name] { return t }
            let stored = try trainer.buffer(source, name, turned: turned)
            let t = graph.placeholder(shape: stored.shape, dataType: .float32, name: name)
            made[name] = t
            feeds[t] = stored
            return t
        }

        func number(_ v: Double) -> MPSGraphTensor { graph.constant(v, dataType: .float32) }

        func linear(_ source: LipWeights, _ name: String, _ x: MPSGraphTensor, bias: Bool = true) throws -> MPSGraphTensor {
            let y = graph.matrixMultiplication(primary: x, secondary: try weight(source, name + "_weight", turned: true), name: nil)
            return bias ? graph.addition(y, try weight(source, name + "_bias"), name: nil) : y
        }

        func norm(_ source: LipWeights, _ name: String, _ x: MPSGraphTensor) throws -> MPSGraphTensor {
            let centred = graph.subtraction(x, graph.mean(of: x, axes: [-1], name: nil), name: nil)
            let variance = graph.mean(of: graph.square(with: centred, name: nil), axes: [-1], name: nil)
            let unit = graph.division(centred, graph.squareRoot(with: graph.addition(variance, number(1e-12), name: nil), name: nil), name: nil)
            return graph.addition(graph.multiplication(unit, try weight(source, name + "_weight"), name: nil), try weight(source, name + "_bias"), name: nil)
        }

        func swish(_ x: MPSGraphTensor) -> MPSGraphTensor { graph.multiplication(x, graph.sigmoid(with: x, name: nil), name: nil) }

        /// [length, width] → [heads, length, width / heads]
        func split(_ x: MPSGraphTensor, _ length: Int) -> MPSGraphTensor {
            let h = LipTrainer.heads
            let parts = graph.reshape(x, shape: [NSNumber(value: length), NSNumber(value: h), NSNumber(value: LipTrainer.width / h)], name: nil)
            return graph.transposeTensor(parts, dimension: 0, withDimension: 1, name: nil)
        }

        /// Attention scores before scaling: a · bᵀ
        func times(_ a: MPSGraphTensor, _ b: MPSGraphTensor) -> MPSGraphTensor {
            graph.matrixMultiplication(primary: a, secondary: graph.transposeTensor(b, dimension: 1, withDimension: 2, name: nil), name: nil)
        }

        /// Turns scores by relative distance [heads, n, 2n-1] into scores by frame [heads, n, n]:
        /// add an empty column, re-wrap the rows, drop the first row, keep the first n columns.
        func shift(_ x: MPSGraphTensor, _ n: Int) -> MPSGraphTensor {
            let h = NSNumber(value: LipTrainer.heads), t = NSNumber(value: n)
            let empty = graph.constant(0, shape: [h, t, 1], dataType: .float32)
            let wrapped = graph.reshape(graph.concatTensors([empty, x], dimension: 2, name: nil), shape: [h, NSNumber(value: 2 * n), t], name: nil)
            let dropped = graph.reshape(graph.sliceTensor(wrapped, dimension: 1, start: 1, length: 2 * n - 1, name: nil),
                                        shape: [h, t, NSNumber(value: 2 * n - 1)], name: nil)
            return graph.sliceTensor(dropped, dimension: 2, start: 0, length: n, name: nil)
        }

        func attend(_ scores: MPSGraphTensor, _ values: MPSGraphTensor, hide: MPSGraphTensor, length: Int) -> MPSGraphTensor {
            let scale = 1 / Double(LipTrainer.width / LipTrainer.heads).squareRoot()
            let weights = graph.softMax(with: graph.addition(graph.multiplication(scores, number(scale), name: nil), hide, name: nil), axis: 2, name: nil)
            let mixed = graph.transposeTensor(graph.matrixMultiplication(primary: weights, secondary: values, name: nil), dimension: 0, withDimension: 1, name: nil)
            return graph.reshape(mixed, shape: [NSNumber(value: length), NSNumber(value: LipTrainer.width)], name: nil)
        }
    }

    // MARK: GPU memory

    /// `turned` stores a linear layer's [output, input] matrix as [input, output].
    private func buffer(_ source: LipWeights, _ name: String, turned: Bool) throws -> MPSGraphTensorData {
        if let made = buffers[name] { return made }
        let entry = try source.entry(name)
        var values = try source.floats(name)
        var shape = entry.shape
        if turned {
            let rows = shape[0], columns = entry.count / rows
            var out = [Float](repeating: 0, count: values.count)
            vDSP_mtrans(values, 1, &out, 1, vDSP_Length(columns), vDSP_Length(rows))
            values = out
            shape = [columns, rows]
        }
        let made = data(values, shape)
        buffers[name] = made
        return made
    }

    private func data(_ values: [Float], _ shape: [Int]) -> MPSGraphTensorData {
        MPSGraphTensorData(device: device, data: values.withUnsafeBytes { Data($0) }, shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
    }

    private func data(ids values: [Int32]) -> MPSGraphTensorData {
        MPSGraphTensorData(device: device, data: values.withUnsafeBytes { Data($0) }, shape: [NSNumber(value: values.count)], dataType: .int32)
    }

    private func read(_ tensor: MPSGraphTensorData, count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        tensor.mpsndarray().readBytes(&out, strideBytes: nil)
        return out
    }
}

/// Repeatable random numbers, so tuning on the same dictations gives the same model.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func gaussian() -> Float {
        let u = Float.random(in: Float.leastNormalMagnitude..<1, using: &self), v = Float.random(in: 0..<1, using: &self)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}
