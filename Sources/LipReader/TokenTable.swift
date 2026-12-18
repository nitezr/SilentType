import Foundation

/// The lip model's output alphabet: `<blank>`, 5,047 SentencePiece pieces, `<eos>`.
/// A piece that starts with "▁" begins a new word.
public struct TokenTable: Sendable {
    public let pieces: [String]

    public init(pieces: [String]) {
        precondition(pieces.count >= 3, "a token table needs <blank>, at least one piece and <eos>")
        self.pieces = pieces
    }

    /// Reads `vocab.txt`: one piece per line, in id order.
    public init(contentsOf url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        self.init(pieces: text.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.isEmpty })
    }

    public var count: Int { pieces.count }
    public var blank: Int { 0 }
    /// `<eos>` doubles as the start symbol.
    public var eos: Int { pieces.count - 1 }

    /// Joins pieces into lower-case text, dropping the start/end symbols.
    public func text(for ids: [Int]) -> String {
        var out = ""
        for id in ids where id != blank && id != eos && id < pieces.count {
            out += pieces[id]
        }
        return out.replacingOccurrences(of: "▁", with: " ")
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
    }
}
