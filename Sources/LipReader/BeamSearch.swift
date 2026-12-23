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
        public var maxTokens = 60
        public var results = 5
        /// How you usually write. Lets your own words win when the lips fit several.
        public var habits: WritingHabits?
        /// Share of each next-word guess that comes from `habits` (0...1).
        public var habitWeight: Float = 0.15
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
        var ctc: CTCPrefixScorer.State
        var score: Float
    }

    /// Best readings first. Empty when the clip is too short to read.
    public func run(_ encoded: EncodedClip) throws -> [Result] {
        guard encoded.frames > 0 else { return [] }
        let scorer = CTCPrefixScorer(logp: encoded.ctc, frames: encoded.frames, vocab: encoded.vocab,
                                     blank: tokens.blank, eos: tokens.eos)
        let w = options.ctcWeight
        var live = [Hypothesis(ids: [tokens.eos], attention: 0, ctc: scorer.initialState(), score: 0)]
        var finished: [Hypothesis] = []
        let limit = min(options.maxTokens, encoded.frames)

        for step in 0..<limit {
            let rows = try network.nextToken(after: live.map(\.ids), memory: encoded)
            var next: [Hypothesis] = []
            for (h, plain) in zip(live, rows) {
                let row = options.habits?.mix(into: plain, after: h.ids.dropFirst(), weight: options.habitWeight) ?? plain
                for token in Self.topIndices(row, count: options.candidatesPerBeam, skipping: tokens.blank) {
                    let ctc = scorer.extend(h.ctc, with: token)
                    let attention = h.attention + row[token]
                    let score = (1 - w) * attention + w * ctc.prefixScore + options.lengthBonus * Float(step + 1)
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
