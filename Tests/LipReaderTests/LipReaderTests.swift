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

final class PieceEncoderTests: XCTestCase {
    /// The real vocabulary is part of the downloaded model, so this runs only where it's installed.
    func testSplitsLikeSentencePiece() throws {
        let vocab = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SilentType/Models/vocab.txt")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: vocab.path), "lip model not installed")
        let encoder = try XCTUnwrap(PieceEncoder(tokens: TokenTable(contentsOf: vocab)))
        XCTAssertEqual(encoder.encode("To test it, open models then AI processing."), [4635, 4566, 2743, 3354, 3146, 4580, 544, 215, 3685, 244])
        XCTAssertEqual(encoder.encode("I\u{2019}m waiting eagerly to reach 200"), [2550, 2, 309, 4877, 1777, 308, 4635, 3820, 518])
        XCTAssertNil(encoder.encode("…"))
    }

    func testNormalise() {
        XCTAssertEqual(PieceEncoder.normalise("It’s  fine, café 9!"), "IT'S FINE CAF 9")
    }
}

final class WritingHabitsTests: XCTestCase {
    private let row: [Float] = [0.01, 0.45, 0.44, 0.05, 0.05].map { log($0) }

    func testYourWordsWinATie() {
        var habits = WritingHabits(eos: 4)
        habits.learn([3, 2])
        habits.learn([3, 2, 1])
        let mixed = habits.mix(into: row, after: [3], weight: 0.2)
        XCTAssertGreaterThan(mixed[2], mixed[1])
        XCTAssertEqual(mixed.map { exp($0) }.reduce(0, +), 1, accuracy: 1e-4)
    }

    func testAWordNeverUsedIsBarelyHeldBack() {
        var habits = WritingHabits(eos: 4)
        habits.learn([3, 2])
        XCTAssertEqual(habits.mix(into: row, after: [3], weight: 0.2)[1], row[1] + log(0.8), accuracy: 1e-4)
    }

    func testNothingLearnedChangesNothing() {
        XCTAssertEqual(WritingHabits(eos: 4).mix(into: row, after: [3], weight: 0.2), row)
    }
}
