import Accelerate
import Foundation

/// Reads and rewrites the weights inside a compiled Core ML lip network (`*.mlmodelc`).
///
/// Core ML can run these networks but can't train them, so tuning reads the weights the app already
/// has on disk, trains on the GPU, and writes a tuned copy that Core ML loads like the original.
/// Nothing extra is downloaded. Weights are 8-bit integers with one scale per output row, or
/// 16-bit floats for the small ones.
struct LipWeights {
    enum Problem: LocalizedError {
        case unreadable(String)
        case missing(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let why): return "The lip model's files can't be read for tuning (\(why))."
            case .missing(let name): return "The lip model has no weight called \(name), so this version can't be tuned."
            }
        }
    }

    struct Entry {
        var shape: [Int]
        /// Byte offsets of the values themselves, past each blob's header.
        var data: Int
        var scale: Int?
        var sharedScale: Float?
        var quantized: Bool
        var count: Int { shape.reduce(1, *) }
    }

    private(set) var entries: [String: Entry] = [:]
    private let blob: Data

    init(model: URL) throws {
        blob = try Data(contentsOf: Self.blobURL(model), options: .alwaysMapped)
        let program = try String(contentsOf: model.appendingPathComponent("model.mil"), encoding: .utf8)
        let head = #/tensor<fp16, \[([0-9, ]+)\]> (\S+) = (const|constexpr_blockwise_shift_scale)\(/#
        let offset = #/offset = uint64\((\d+)\)/#
        let inlineScale = #/scale = tensor<fp16, \[[0-9, ]+\]>\(\[+(0x[0-9a-fp.+-]+)\]+\)/#

        // Convolutions merged with their batch norm lose their names in the export (`const_834`…).
        // They are recovered by position: first the visual front-end, then one depthwise
        // convolution in each encoder layer.
        var frontend = 0
        var layer: Int?
        for line in program.split(separator: "\n") where line.contains("BLOBFILE(") {
            guard let m = try head.firstMatch(in: line) else { continue }
            var name = String(m.2)
            for suffix in ["_quantized", "_to_fp16"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
            if name.hasPrefix("p_") || name.hasPrefix("c_") { name.removeFirst(2) }
            if let l = try #/^encoder_encoders_(\d+)_/#.firstMatch(in: name) { layer = Int(l.1) }

            let shape = m.1.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if name.hasPrefix("const_") {
                let part = shape.count > 1 ? "weight" : "bias"
                if let layer {
                    name = "encoder_encoders_\(layer)_depthwise_\(part)"
                } else {
                    name = "frontend_\(frontend / 2)_\(part)"
                    frontend += 1
                }
            }
            let offsets = line.matches(of: offset).compactMap { Int($0.1) }
            guard let first = offsets.first else { continue }
            let quantized = m.3 != "const"
            var entry = Entry(shape: shape, data: try payload(first), quantized: quantized)
            if quantized {
                if offsets.count > 1 {
                    entry.scale = try payload(offsets[1])
                } else if let s = try inlineScale.firstMatch(in: line) {
                    entry.sharedScale = Float(String(s.1))
                }
                guard entry.scale != nil || entry.sharedScale != nil else { throw Problem.unreadable(name) }
            }
            let bytes = entry.count * (quantized ? 1 : 2)
            guard entry.data + bytes <= blob.count, entry.scale.map({ $0 + shape[0] * 2 <= blob.count }) ?? true else {
                throw Problem.unreadable(name)
            }
            entries[name] = entry
        }
        guard !entries.isEmpty else { throw Problem.unreadable("no weights found") }
    }

    private static func blobURL(_ model: URL) -> URL { model.appendingPathComponent("weights/weight.bin") }

    /// Each blob starts with a 64-byte header: a marker, the type, the size, then where the values are.
    private func payload(_ header: Int) throws -> Int {
        guard header + 64 <= blob.count, blob.load(UInt32.self, at: header) == 0xDEAD_BEEF else {
            throw Problem.unreadable("unexpected layout")
        }
        return Int(blob.load(UInt64.self, at: header + 16))
    }

    func entry(_ name: String) throws -> Entry {
        guard let e = entries[name] else { throw Problem.missing(name) }
        return e
    }

    /// The weight as 32-bit floats, in its stored order.
    func floats(_ name: String) throws -> [Float] {
        let e = try entry(name)
        guard e.quantized else { return halves(at: e.data, count: e.count) }
        var out = [Float](repeating: 0, count: e.count)
        let rows = e.scale == nil ? 1 : e.shape[0]
        let width = e.count / rows
        let scales = e.scale.map { halves(at: $0, count: rows) } ?? [e.sharedScale ?? 0]
        blob.withUnsafeBytes { raw in
            out.withUnsafeMutableBufferPointer { dst in
                let src = raw.baseAddress!.advanced(by: e.data).assumingMemoryBound(to: Int8.self)
                vDSP_vflt8(src, 1, dst.baseAddress!, 1, vDSP_Length(e.count))
                for r in 0..<rows {
                    var s = scales[r]
                    let row = dst.baseAddress! + r * width
                    vDSP_vsmul(row, 1, &s, row, 1, vDSP_Length(width))
                }
            }
        }
        return out
    }

    private func halves(at offset: Int, count: Int) -> [Float] {
        (0..<count).map { Float(Float16(bitPattern: blob.load(UInt16.self, at: offset + $0 * 2))) }
    }

    /// Copies `model` to `destination` with some weights replaced, rounded the way the export rounds them.
    static func write(copyOf model: URL, to destination: URL, replacing changes: [String: [Float]]) throws {
        let weights = try LipWeights(model: model)
        let files = FileManager.default
        try? files.removeItem(at: destination)
        try files.copyItem(at: model, to: destination)
        let handle = try FileHandle(forWritingTo: blobURL(destination))
        defer { try? handle.close() }
        for (name, values) in changes {
            let e = try weights.entry(name)
            guard e.quantized, let scaleOffset = e.scale, values.count == e.count else { throw Problem.missing(name) }
            let width = e.count / e.shape[0]
            var data = [Int8](repeating: 0, count: e.count)
            var scales = [UInt16](repeating: 0, count: e.shape[0])
            for r in 0..<e.shape[0] {
                let row = values[(r * width)..<((r + 1) * width)]
                let peak = row.reduce(Float(0)) { max($0, abs($1)) }
                let scale = Float16(max(peak / 127, 1e-7))
                scales[r] = scale.bitPattern
                for (i, v) in row.enumerated() {
                    data[r * width + i] = Int8(max(-127, min(127, (v / Float(scale)).rounded())))
                }
            }
            try handle.seek(toOffset: UInt64(e.data))
            try handle.write(contentsOf: data.withUnsafeBytes { Data($0) })
            try handle.seek(toOffset: UInt64(scaleOffset))
            try handle.write(contentsOf: scales.withUnsafeBytes { Data($0) })
        }
    }
}

private extension Data {
    func load<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) }
    }
}
