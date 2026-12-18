import XCTest
@testable import LipReader

final class TokenTableTests: XCTestCase {
    func testJoinsPiecesIntoLowercaseWords() {
        let table = TokenTable(pieces: ["<blank>", "▁HELLO", "▁WOR", "LD", "<eos>"])
        XCTAssertEqual(table.text(for: [1, 2, 3]), "hello world")
        XCTAssertEqual(table.eos, 4)
    }
}

final class CTCPrefixScorerTests: XCTestCase {
    /// Two frames, three symbols (blank, a, eos). Brute-force the CTC probability of "a".
    func testPrefixScoreMatchesBruteForce() {
        let p: [[Float]] = [[0.5, 0.4, 0.1], [0.3, 0.6, 0.1]]
        let logp = p.flatMap { $0.map { log($0) } }
        let scorer = CTCPrefixScorer(logp: logp, frames: 2, vocab: 3, blank: 0, eos: 2)
        let start = scorer.initialState()
        let a = scorer.extend(start, with: 1)
        let full = scorer.extend(a, with: 2)   // eos: probability of exactly "a"
        // Paths for "a" over 2 frames: a-a, a-blank, blank-a
        let expected = 0.4 * 0.6 + 0.4 * 0.3 + 0.5 * 0.6
        XCTAssertEqual(exp(full.prefixScore), Float(expected), accuracy: 1e-4)
    }
}

/// A fake network that always prefers the tokens of "hi" and then eos.
private struct ScriptedNetwork: LipNetwork {
    let script = [1, 2, 3]
    func encode(_ clip: MouthClip) throws -> EncodedClip {
        let frames = 6, vocab = 4
        var ctc = [Float](repeating: log(0.01), count: frames * vocab)
        for t in 0..<frames {
            let token = t < 2 ? 1 : t < 4 ? 2 : 0
            ctc[t * vocab + token] = log(0.97)
        }
        return EncodedClip(frames: frames, vocab: vocab, ctc: ctc, memory: nil)
    }

    func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
        prefixes.map { prefix in
            let want = prefix.count - 1 < script.count ? script[prefix.count - 1] : 3
            return (0..<4).map { $0 == want ? log(0.9) : log(0.1 / 3) }
        }
    }
}

final class BeamSearchTests: XCTestCase {
    func testFindsTheScriptedSentence() throws {
        let tokens = TokenTable(pieces: ["<blank>", "▁H", "I", "<eos>"])
        let search = BeamSearch(network: ScriptedNetwork(), tokens: tokens)
        let clip = MouthClip(pixels: [Float](repeating: 0, count: 6 * 88 * 88), frameCount: 6)
        let results = try search.run(try ScriptedNetwork().encode(clip))
        XCTAssertEqual(results.first?.text, "hi")
    }
}
