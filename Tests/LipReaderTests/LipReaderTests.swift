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

/// Reads every clip as "hi", and remembers how long each one was.
private final class CountingNetwork: LipNetwork, @unchecked Sendable {
    private(set) var lengths: [Int] = []
    func encode(_ clip: MouthClip) throws -> EncodedClip {
        lengths.append(clip.frameCount)
        return try ScriptedNetwork().encode(clip)
    }
    func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
        try ScriptedNetwork().nextToken(after: prefixes, memory: memory)
    }
}

final class PhraseTests: XCTestCase {
    private let table = TokenTable(pieces: ["<blank>", "▁H", "I", "<eos>"])

    /// A clip that flickers while the mouth moves and holds still inside `still`.
    private func clip(_ frames: Int, still: [Range<Int>]) -> MouthClip {
        let size = MouthClip.side * MouthClip.side
        var level: Float = 0
        var pixels: [Float] = []
        pixels.reserveCapacity(frames * size)
        for i in 0..<frames {
            if !still.contains(where: { $0.contains(i) }) { level = i % 2 == 0 ? 1 : 0 }
            pixels.append(contentsOf: repeatElement(level, count: size))
        }
        return MouthClip(pixels: pixels, frameCount: frames)
    }

    func testCutsInThePausesAndKeepsEveryFrame() {
        let phrases = PhraseSplitter.phrases(motion: PhraseSplitter.motion(clip(1_100, still: [330..<350, 760..<780])))
        XCTAssertEqual(phrases.count, 3)
        XCTAssertTrue((330...350).contains(phrases[0].upperBound), "\(phrases)")
        XCTAssertTrue((760...780).contains(phrases[1].upperBound), "\(phrases)")
        XCTAssertEqual(phrases.flatMap { Array($0) }, Array(0..<1_100))
    }

    func testEveryPhraseFitsTheModel() {
        for lengths in [PhraseSplitter.Lengths.final, .live] {
            for extra in [1, 49, 60, 312, 1_800] {
                let frames = lengths.whole + extra
                let phrases = PhraseSplitter.phrases(motion: (0..<frames).map { Float($0 % 7) }, lengths: lengths)
                XCTAssertGreaterThan(phrases.count, 1)
                XCTAssertTrue(phrases.allSatisfy { (50...lengths.latest).contains($0.count) }, "\(frames): \(phrases)")
                XCTAssertEqual(phrases.last?.upperBound, frames)
            }
        }
    }

    func testClipsTheModelCanTakeAreReadWhole() throws {
        let network = CountingNetwork()
        XCTAssertEqual(try LipReader(network: network, tokens: table).read(clip(500, still: [240..<260])).first?.text, "hi")
        XCTAssertEqual(network.lengths, [500])
    }

    func testLongClipsAreReadPhraseByPhrase() throws {
        let network = CountingNetwork()
        let best = try LipReader(network: network, tokens: table).read(clip(1_100, still: [330..<350, 760..<780])).first
        XCTAssertEqual(best?.text, "hi hi hi")
        XCTAssertEqual(network.lengths.reduce(0, +), 1_100)
    }

    func testAStillMouthIsNotRead() throws {
        let network = CountingNetwork()
        let best = try LipReader(network: network, tokens: table).read(clip(1_100, still: [240..<1_100])).first
        XCTAssertEqual(best?.text, "hi")
    }

    func testEachReadingJoinsThePhrases() {
        func result(_ text: String) -> BeamSearch.Result { .init(tokens: [1], text: text, score: -1) }
        let joined = LipReader.join([[result("send it"), result("tend it")], [], [result("today")]], limit: 5)
        XCTAssertEqual(joined.map(\.text), ["send it today", "tend it today"])
        XCTAssertEqual(LipReader.join([[], []], limit: 5), [])
    }

    func testLiveWordsReadFinishedPhrasesOnce() throws {
        let network = CountingNetwork()
        let reader = LipReader(network: network, tokens: table)
        var draft = LipDraft()
        let long = clip(380, still: [180..<200])
        XCTAssertEqual(try draft.update(long.part(0..<5), reader: reader), "")
        XCTAssertEqual(try draft.update(long.part(0..<360), reader: reader), "hi hi")
        XCTAssertEqual(network.lengths.count, 2)
        XCTAssertEqual(try draft.update(long, reader: reader), "hi hi")
        XCTAssertEqual(network.lengths.count, 3, "only the phrase still being mouthed is read again")
    }

    func testStoppingEndsARead() async {
        let reader = LipReader(network: CountingNetwork(), tokens: table), input = clip(60, still: [])
        let task = Task { () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            do { _ = try reader.read(input); return false } catch { return error is CancellationError }
        }
        task.cancel()
        let stopped = await task.value
        XCTAssertTrue(stopped)
    }
}

final class ClipBuilderTests: XCTestCase {
    func testTellsMouthingFromAStillMouth() {
        func moved(_ openness: (Int) -> Float) -> Bool {
            var clip = ClipBuilder()
            for i in 0..<60 { clip.add(MouthCrop(time: Double(i) / 30, pixels: [], openness: openness(i))) }
            return clip.mouthMoved
        }
        XCTAssertTrue(moved { 0.4 + 0.12 * sin(Float($0) / 3) })
        XCTAssertFalse(moved { 0.4 + 0.01 * sin(Float($0) / 3) })
        XCTAssertFalse(moved { $0 == 30 ? 0.9 : 0.4 }, "one bad frame isn't movement")
    }
}

final class SecondReaderTests: XCTestCase {
    private static let table = TokenTable(pieces: ["<blank>", "▁H", "I", "<eos>"])

    /// Prefers "hi" or "h", by the given probability that a sentence goes on after its first piece.
    private struct Opinion: LipNetwork {
        let goesOn: Float
        func encode(_ clip: MouthClip) throws -> EncodedClip { EncodedClip(frames: clip.frameCount, vocab: 4, ctc: [], memory: nil) }
        func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
            prefixes.map { prefix in
                let p: [Float] = switch prefix.last {
                case 3: [0.01, 0.97, 0.01, 0.01]
                case 1: [0.005, 0.005, goesOn, 0.99 - goesOn]
                default: [0.01, 0.01, 0.01, 0.97]
                }
                return p.map { log($0) }
            }
        }
    }

    private func spell(_ text: String) -> [Int]? { ["h": [1], "hi": [1, 2]][text] }
    private let clip = MouthClip(pixels: [Float](repeating: 0, count: 10 * 88 * 88), frameCount: 10)

    func testScoresMatchTheSearch() throws {
        let search = BeamSearch(network: Opinion(goesOn: 0.7), tokens: Self.table)
        let encoded = try Opinion(goesOn: 0.7).encode(clip)
        let found = try search.run(encoded)
        XCTAssertEqual(found.first?.text, "hi")
        // A result's tokens end with <eos>, which score adds itself.
        let scores = try search.score(found.map { $0.tokens.filter { $0 != 3 } }, encoded)
        for (a, b) in zip(found, scores) { XCTAssertEqual(a.score, b, accuracy: 1e-3) }
    }

    func testScoresMatchTheSearchWithCTC() throws {
        let network = ScriptedNetwork(), search = BeamSearch(network: network, tokens: Self.table)
        let encoded = try network.encode(clip), best = try XCTUnwrap(try search.run(encoded).first)
        XCTAssertEqual(try search.score([[1, 2]], encoded)[0], best.score, accuracy: 1e-3)
    }

    func testMoreSentencesThanTheDecoderTakesAtOnce() throws {
        struct Strict: LipNetwork {
            func encode(_ clip: MouthClip) throws -> EncodedClip { try Opinion(goesOn: 0.5).encode(clip) }
            func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
                XCTAssertLessThanOrEqual(prefixes.count, 16)
                XCTAssertEqual(Set(prefixes.map(\.count)).count, 1)
                return try Opinion(goesOn: 0.5).nextToken(after: prefixes, memory: memory)
            }
        }
        let scores = try BeamSearch(network: Strict(), tokens: Self.table).score((0..<20).map { $0 % 2 == 0 ? [1] : [1, 2] }, try Strict().encode(clip))
        XCTAssertEqual(Set(scores[0..<20].enumerated().filter { $0.offset % 2 == 0 }.map(\.element)).count, 1)
        XCTAssertEqual(scores.count, 20)
    }

    func testTheSurerReaderDecides() throws {
        let spell = self.spell
        func best(_ first: Float, _ second: Float) throws -> String? {
            let reader = LipReader(network: Opinion(goesOn: first), tokens: Self.table)
            reader.second = SecondReader(network: Opinion(goesOn: second), tokens: Self.table, encodeFirst: { spell($0) }, encodeSecond: { spell($0) })
            return try reader.read(clip).first?.text
        }
        XCTAssertEqual(try best(0.55, 0.01), "h", "the second reader is sure")
        XCTAssertEqual(try best(0.98, 0.45), "hi", "the first reader is sure")
    }

    func testAFailingSecondReaderLeavesTheFirstOnesAnswer() throws {
        struct Broken: LipNetwork {
            func encode(_ clip: MouthClip) throws -> EncodedClip { EncodedClip(frames: clip.frameCount, vocab: 4, ctc: [], memory: nil) }
            func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] { throw CoreMLLipNetwork.LoadError.missing("numbers") }
        }
        let spell = self.spell
        let reader = LipReader(network: Opinion(goesOn: 0.98), tokens: Self.table)
        reader.second = SecondReader(network: Broken(), tokens: Self.table, encodeFirst: { spell($0) }, encodeSecond: { spell($0) })
        XCTAssertEqual(try reader.read(clip).first?.text, "hi")
    }

    func testFlareVocabulary() throws {
        let vocabulary = try FlareVocabulary("<blank>\n<s>\n<unk>\n▁hel\t-3\nlo\t-3\n▁hello\t-5\n▁\t-4\n<eos>\n")
        XCTAssertEqual(vocabulary.encoder.encode("Hello, hello"), [5, 5])
        XCTAssertEqual(vocabulary.tokens.text(for: [3, 4]), "hello")
        XCTAssertNil(vocabulary.encoder.encode("zoo"))
        XCTAssertThrowsError(try FlareVocabulary("nonsense"))
    }

    func testClipsKeepTheFaceOnlyWhenEveryFrameHasOne() throws {
        func build(faces: Int) throws -> MouthClip {
            var builder = ClipBuilder()
            let size = MouthCrop.side * MouthCrop.side
            for i in 0..<20 {
                builder.add(MouthCrop(time: Double(i) / 25, pixels: [UInt8](repeating: 100, count: size),
                                      face: i < faces ? [UInt8](repeating: 200, count: size) : nil, openness: 0))
            }
            return try XCTUnwrap(builder.build())
        }
        let whole = try build(faces: 20)
        XCTAssertEqual(whole.face?.count, whole.pixels.count)
        XCTAssertGreaterThan(try XCTUnwrap(whole.face?.first), whole.pixels[0])
        XCTAssertEqual(whole.part(3..<8).face?.count, 5 * 88 * 88)
        XCTAssertNil(try build(faces: 19).face)
    }

    func testNoticesAMouthPastTheEdge() {
        let frame = CGSize(width: 1280, height: 720)
        func check(_ x: CGFloat, _ y: CGFloat) -> MouthCrop.CutOff? { MouthTracker.cutOff(center: CGPoint(x: x, y: y), reach: 100, frame: frame) }
        XCTAssertNil(check(640, 360))
        XCTAssertNil(check(640, 75)) // an eighth is missing: only neck and collar
        XCTAssertEqual(check(640, 60), .bottom)
        XCTAssertEqual(check(640, 680), .elsewhere)
        XCTAssertEqual(check(50, 360), .elsewhere)
        XCTAssertEqual(check(1240, 360), .elsewhere)
    }
}
