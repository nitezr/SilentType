import Foundation

/// Splits a sentence into a lip model's word pieces: the split with the highest total score,
/// the same one SentencePiece picked when the model was trained.
public struct PieceEncoder: Sendable {
    private let ids: [String: Int]
    private let scores: [Float]
    private let unknown: Int
    private let longest: Int
    private let lowercase: Bool

    /// nil when the vocabulary isn't the one the built-in scores belong to.
    public init?(tokens: TokenTable) {
        let scores = PieceScores.values
        guard tokens.count == scores.count + 2, let unknown = tokens.pieces.firstIndex(of: "<unk>") else { return nil }
        self.init(pieces: tokens.pieces, scores: [0] + scores + [0], unknown: unknown, lowercase: false)
    }

    /// For a vocabulary that comes with its own scores. `lowercase` when its pieces are lower case.
    init(pieces: [String], scores: [Float], unknown: Int, lowercase: Bool) {
        self.scores = scores
        self.unknown = unknown
        self.lowercase = lowercase
        ids = Dictionary(pieces.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        longest = pieces.map(\.count).max() ?? 1
    }

    /// Upper case, with only letters, digits and apostrophes, as in the training text.
    public static func normalise(_ text: String) -> String {
        let upper = text.replacingOccurrences(of: "\u{2019}", with: "'").uppercased()
        let kept = upper.unicodeScalars.map { s -> Character in
            ("A"..."Z").contains(s) || ("0"..."9").contains(s) || s == "'" ? Character(s) : " "
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// nil when the sentence has a character the model has never written, or nothing to write.
    public func encode(_ text: String) -> [Int]? {
        let upper = Self.normalise(text), clean = lowercase ? upper.lowercased() : upper
        guard !clean.isEmpty else { return nil }
        let chars = Array("▁" + clean.replacingOccurrences(of: " ", with: "▁"))
        // An unknown character costs more than any real piece.
        let unknownScore = (scores.filter { $0 > PieceScores.unused }.min() ?? 0) - 10
        var best = [Float](repeating: -.infinity, count: chars.count + 1)
        var from = [(start: Int, id: Int)](repeating: (0, 0), count: chars.count + 1)
        best[0] = 0
        for start in 0..<chars.count where best[start] > -.infinity {
            for end in (start + 1)...min(chars.count, start + longest) {
                let piece = String(chars[start..<end])
                let id: Int, score: Float
                if let known = ids[piece], known != unknown, scores[known] > PieceScores.unused {
                    (id, score) = (known, scores[known])
                } else if end == start + 1 {
                    (id, score) = (unknown, unknownScore)
                } else { continue }
                if best[start] + score > best[end] {
                    best[end] = best[start] + score
                    from[end] = (start, id)
                }
            }
        }
        var out: [Int] = []
        var end = chars.count
        while end > 0 {
            out.append(from[end].id)
            end = from[end].start
        }
        return out.contains(unknown) ? nil : out.reversed()
    }
}
