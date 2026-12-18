import Foundation

/// Scores growing token prefixes against the CTC output, so the beam search can weigh "how well
/// does this prefix explain every frame" alongside the attention decoder.
///
/// For a prefix g, `nonBlank[t]` and `blank[t]` are the log-probabilities that frames 0...t emit
/// g with the last frame on g's last token or on a blank. Extending g by token c updates both
/// arrays in one pass over the frames (Watanabe et al., 2017, "Hybrid CTC/attention").
struct CTCPrefixScorer {
    struct State {
        var nonBlank: [Float]
        var blank: [Float]
        /// log P(g... as a prefix of the full emission)
        var prefixScore: Float
        var lastToken: Int?
    }

    let frames: Int
    let vocab: Int
    let blankID: Int
    let eosID: Int
    /// Row-major [frames][vocab] log-probabilities.
    let logp: [Float]

    init(logp: [Float], frames: Int, vocab: Int, blank: Int, eos: Int) {
        precondition(logp.count == frames * vocab, "CTC output has the wrong size")
        self.logp = logp
        self.frames = frames
        self.vocab = vocab
        self.blankID = blank
        self.eosID = eos
    }

    @inline(__always)
    private func p(_ t: Int, _ token: Int) -> Float { logp[t * vocab + token] }

    /// The empty prefix: nothing emitted yet, so only all-blank paths survive.
    func initialState() -> State {
        var blank = [Float](repeating: LogMath.zero, count: frames)
        var running: Float = 0
        for t in 0..<frames {
            running += p(t, blankID)
            blank[t] = running
        }
        return State(nonBlank: [Float](repeating: LogMath.zero, count: frames), blank: blank,
                     prefixScore: 0, lastToken: nil)
    }

    /// The state after appending `token` to the prefix described by `state`.
    func extend(_ state: State, with token: Int) -> State {
        if token == eosID {
            // The whole sentence: every frame must be accounted for.
            let full = LogMath.add(state.nonBlank[frames - 1], state.blank[frames - 1])
            return State(nonBlank: state.nonBlank, blank: state.blank, prefixScore: full, lastToken: token)
        }
        var nonBlank = [Float](repeating: LogMath.zero, count: frames)
        var blank = [Float](repeating: LogMath.zero, count: frames)
        let isFirst = state.lastToken == nil
        nonBlank[0] = isFirst ? p(0, token) : LogMath.zero
        var score = nonBlank[0]
        if frames > 1 {
            for t in 1..<frames {
                // A repeated token needs a blank between its two emissions.
                let before = token == state.lastToken
                    ? state.blank[t - 1]
                    : LogMath.add(state.nonBlank[t - 1], state.blank[t - 1])
                let emit = p(t, token)
                nonBlank[t] = LogMath.add(nonBlank[t - 1], before) + emit
                blank[t] = LogMath.add(nonBlank[t - 1], blank[t - 1]) + p(t, blankID)
                score = LogMath.add(score, before + emit)
            }
        }
        return State(nonBlank: nonBlank, blank: blank, prefixScore: score, lastToken: token)
    }
}
