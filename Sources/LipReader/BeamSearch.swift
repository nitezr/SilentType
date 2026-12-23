import Foundation

/// Joint CTC/attention beam search: the attention decoder proposes the next token, the CTC scorer
/// checks the proposal against every frame, and the two scores are mixed with `ctcWeight`.
public struct BeamSearch: Sendable {
    public struct Options: Sendable {
        public var beamWidth = 10
        /// Candidates per hypothesis taken from the decoder before CTC scoring.
        public var candidatesPerBeam = 15
        public var ctcWeight: Float = 0.1
        /// Added per token, to stop the search preferring very short sentences.
        public var lengthBonus: Float = 0.0
        /// The exported decoder takes 96 pieces, including the start symbol.
        public var maxTokens = 95
        public var results = 5
        public init() {}
    }

    public struct Result: Sendable, Equatable {
        public let tokens: [Int]
        public let text: String
        public let score: Float
    }

    let network: LipNetwork
    let tokens: TokenTable
    public var options: Options

    public init(network: LipNetwork, tokens: TokenTable, options: Options = Options()) {
        self.network = network
        self.tokens = tokens
        self.options = options
    }

    private struct Hypothesis {
        var ids: [Int]          // starts with <eos> as the start symbol
        var attention: Float
        var ctc: CTCPrefixScorer.State?
        var score: Float
    }

    /// Best readings first. Empty when the clip is too short to read.
    public func run(_ encoded: EncodedClip) throws -> [Result] {
        guard encoded.frames > 0 else { return [] }
        let scorer = scorer(for: encoded)
        let w = scorer == nil ? 0 : options.ctcWeight
        var live = [Hypothesis(ids: [tokens.eos], attention: 0, ctc: scorer?.initialState(), score: 0)]
        var finished: [Hypothesis] = []
        let limit = min(options.maxTokens, encoded.frames)

        for step in 0..<limit {
            try Task.checkCancellation()
            let rows = try network.nextToken(after: live.map(\.ids), memory: encoded)
            var next: [Hypothesis] = []
            for (h, row) in zip(live, rows) {
                for token in Self.topIndices(row, count: options.candidatesPerBeam, skipping: tokens.blank) {
                    let ctc = h.ctc.flatMap { scorer?.extend($0, with: token) }
                    let attention = h.attention + row[token]
                    let score = (1 - w) * attention + w * (ctc?.prefixScore ?? 0) + options.lengthBonus * Float(step + 1)
                    guard score.isFinite else { continue }
                    next.append(Hypothesis(ids: h.ids + [token], attention: attention, ctc: ctc, score: score))
                }
            }
            next.sort { $0.score > $1.score }
            live = []
            for h in next.prefix(options.beamWidth) {
                if h.ids.last == tokens.eos { finished.append(h) } else { live.append(h) }
            }
            // Stop once nothing alive can still beat the best finished sentence.
            if live.isEmpty { break }
            if let best = finished.map(\.score).max(), let top = live.first?.score, best > top,
               finished.count >= options.results { break }
        }
        if finished.isEmpty { finished = live }

        var seen = Set<String>()
        var out: [Result] = []
        for h in finished.sorted(by: { $0.score > $1.score }) {
            let text = tokens.text(for: h.ids)
            guard !text.isEmpty, seen.insert(text).inserted else { continue }
            out.append(Result(tokens: Array(h.ids.dropFirst()), text: text, score: h.score))
            if out.count == options.results { break }
        }
        return out
    }

    /// The exported decoders take this many prefixes at once.
    static let largestBatch = 16

    /// How well each sentence explains the clip, on the same scale as `Result.score`. `sentences` are
    /// token ids without the start and end symbols.
    func score(_ sentences: [[Int]], _ encoded: EncodedClip) throws -> [Float] {
        let full = sentences.map { [tokens.eos] + $0 + [tokens.eos] }
        var attention = [Float](repeating: 0, count: full.count)
        for length in 1..<max(1, full.map(\.count).max() ?? 0) {
            try Task.checkCancellation()
            // Shorter sentences drop out as they end, so every prefix in a call is the same length.
            let going = full.indices.filter { full[$0].count > length }
            for start in stride(from: 0, to: going.count, by: Self.largestBatch) {
                let batch = going[start..<min(start + Self.largestBatch, going.count)]
                let rows = try network.nextToken(after: batch.map { Array(full[$0].prefix(length)) }, memory: encoded)
                for (i, row) in zip(batch, rows) { attention[i] += row[full[i][length]] }
            }
        }
        guard let scorer = scorer(for: encoded) else { return attention }
        let w = options.ctcWeight
        return zip(full, attention).map { ids, attention in
            let ctc = ids.dropFirst().reduce(scorer.initialState()) { scorer.extend($0, with: $1) }.prefixScore
            return (1 - w) * attention + w * ctc
        }
    }

    private func scorer(for encoded: EncodedClip) -> CTCPrefixScorer? {
        guard !encoded.ctc.isEmpty else { return nil }
        return CTCPrefixScorer(logp: encoded.ctc, frames: encoded.frames, vocab: encoded.vocab,
                               blank: tokens.blank, eos: tokens.eos)
    }

    static func topIndices(_ row: [Float], count: Int, skipping skip: Int) -> [Int] {
        var best: [(Int, Float)] = []
        best.reserveCapacity(count + 1)
        for (i, v) in row.enumerated() where i != skip {
            if best.count < count {
                best.append((i, v))
                if best.count == count { best.sort { $0.1 > $1.1 } }
            } else if v > best[count - 1].1 {
                var j = count - 1
                best[j] = (i, v)
                while j > 0 && best[j].1 > best[j - 1].1 { best.swapAt(j, j - 1); j -= 1 }
            }
        }
        if best.count < count { best.sort { $0.1 > $1.1 } }
        return best.map(\.0)
    }
}
