import Foundation

/// How you usually write, learned from your own sentences: which word pieces tend to follow which.
///
/// Many words look the same on the lips (p/b/m, t/d/n), so the lip model alone often has to guess.
/// Mixing in a little of your own habits lets the words you actually use win those guesses. The
/// lip model keeps `1 - weight` of every guess, so a word you've never used is barely held back.
public struct WritingHabits: Sendable {
    /// Longest run of earlier pieces that is looked at.
    static let reach = 3

    private struct Next: Sendable {
        var counts: [Int: Float] = [:]
        var total: Float = 0
        mutating func add(_ id: Int, _ n: Float) { counts[id, default: 0] += n; total += n }
    }

    private var tables: [[Int]: Next] = [:]
    private let eos: Int
    public private(set) var sentences = 0

    public init(eos: Int) { self.eos = eos }

    /// Learns one sentence, already split into word pieces.
    public mutating func learn(_ pieces: [Int], times: Float = 1) {
        guard !pieces.isEmpty else { return }
        sentences += 1
        let ids = pieces + [eos]
        for i in ids.indices {
            for length in 0...min(Self.reach, i) {
                tables[Array(ids[(i - length)..<i]), default: Next()].add(ids[i], times)
            }
        }
    }

    /// Learns a word or name that can turn up anywhere in a sentence.
    public mutating func learn(word pieces: [Int], times: Float = 1) {
        for i in pieces.indices {
            for length in 0...min(Self.reach, i) {
                tables[Array(pieces[(i - length)..<i]), default: Next()].add(pieces[i], times)
            }
        }
    }

    /// Probability of each piece that has been seen, given the pieces before it. Longer matches
    /// count for more the more often they were seen (Witten-Bell smoothing).
    func next(after pieces: ArraySlice<Int>) -> [Int: Float] {
        var out: [Int: Float] = [:]
        let context = Array(pieces.suffix(Self.reach))
        for length in 0...context.count {
            guard let table = tables[Array(context.suffix(length))], table.total > 0 else { break }
            let trust = table.total / (table.total + Float(table.counts.count))
            for id in out.keys { out[id]! *= 1 - trust }
            for (id, n) in table.counts { out[id, default: 0] += trust * n / table.total }
        }
        return out
    }

    /// `row` is the lip model's log-probabilities for the next piece.
    func mix(into row: [Float], after pieces: ArraySlice<Int>, weight: Float) -> [Float] {
        guard weight > 0, !tables.isEmpty else { return row }
        let keep = log(1 - weight)
        var out = row.map { $0 + keep }
        for (id, p) in next(after: pieces) where id < out.count {
            out[id] = LogMath.add(out[id], log(weight * p))
        }
        return out
    }
}
