import Foundation

/// Lip reading end to end: clip in, ranked readings out.
public final class LipReader: @unchecked Sendable {
    public let network: LipNetwork
    public let tokens: TokenTable
    public var options = BeamSearch.Options()

    /// A different model that reads the same clip. Both propose sentences and both score them all.
    public var second: SecondReader?

    public init(network: LipNetwork, tokens: TokenTable) {
        self.network = network
        self.tokens = tokens
    }

    static let minimumFrames = 8
    /// When and where long clips are split.
    public var lengths = PhraseSplitter.Lengths.final

    /// Best reading first; empty if the clip is too short or nothing could be read.
    public func read(_ clip: MouthClip) throws -> [BeamSearch.Result] {
        guard clip.frameCount > lengths.whole else { return try readTogether(clip) }
        let motion = PhraseSplitter.motion(clip)
        let phrases = PhraseSplitter.moving(PhraseSplitter.phrases(motion: motion, lengths: lengths), motion: motion)
        return Self.join(try phrases.map { try readTogether(clip.part($0)) }, limit: options.results)
    }

    /// With a second reader: the sentences either one proposes, best weighted score first.
    private func readTogether(_ clip: MouthClip) throws -> [BeamSearch.Result] {
        guard let second, clip.frameCount >= Self.minimumFrames else { return try readWhole(clip, options: options) }
        var wide = options
        wide.results = SecondReader.proposals
        try Task.checkCancellation()
        let mine = BeamSearch(network: network, tokens: tokens, options: wide)
        let theirs = BeamSearch(network: second.network, tokens: second.tokens, options: wide)
        let encoded = try network.encode(clip)
        let first = try mine.run(encoded)
        do {
            return try combine(first, mine, encoded, with: second, theirs, clip)
        } catch let error where !(error is CancellationError) {
            // The first reader's answer still stands when the second one fails.
            NSLog("Second lip reader failed: %@", String(describing: error))
            return Array(first.prefix(options.results))
        }
    }

    private func combine(_ first: [BeamSearch.Result], _ mine: BeamSearch, _ encoded: EncodedClip,
                         with second: SecondReader, _ theirs: BeamSearch, _ clip: MouthClip) throws -> [BeamSearch.Result] {
        let encodedAgain = try second.network.encode(clip)
        let other = try theirs.run(encodedAgain)

        var seen = Set<String>()
        let candidates = (first + other).compactMap { r -> (text: String, mine: [Int], theirs: [Int])? in
            // "<unk>" is a sound FLARE couldn't spell, not a word.
            guard !r.text.contains("<"), seen.insert(r.text).inserted, let a = second.encodeFirst(r.text), let b = second.encodeSecond(r.text),
                  max(a.count, b.count) <= options.maxTokens else { return nil }
            return (r.text, a, b)
        }
        guard !candidates.isEmpty else { return Array(first.prefix(options.results)) }
        let a = try Self.scores(candidates.map(\.mine), found: first, mine, encoded)
        let b = try Self.scores(candidates.map(\.theirs), found: other, theirs, encodedAgain)
        let w = SecondReader.firstWeight
        return candidates.indices
            .map { BeamSearch.Result(tokens: candidates[$0].mine, text: candidates[$0].text, score: w * a[$0] + (1 - w) * b[$0]) }
            .sorted { $0.score > $1.score }
            .prefix(options.results).map { $0 }
    }

    /// Scores for `sentences`, reusing the ones the search already worked out.
    private static func scores(_ sentences: [[Int]], found: [BeamSearch.Result], _ search: BeamSearch, _ encoded: EncodedClip) throws -> [Float] {
        let eos = search.tokens.eos
        var known: [[Int]: Float] = [:]
        for r in found where r.tokens.last == eos { known[Array(r.tokens.dropLast())] = r.score }
        let rest = sentences.filter { known[$0] == nil }
        for (s, score) in zip(rest, try search.score(rest, encoded)) { known[s] = score }
        return sentences.map { known[$0] ?? -.infinity }
    }

    /// The first reader alone: for live words, and for everything when there is no second one.
    func readWhole(_ clip: MouthClip, options: BeamSearch.Options) throws -> [BeamSearch.Result] {
        guard clip.frameCount >= Self.minimumFrames else { return [] }
        try Task.checkCancellation()
        let encoded = try network.encode(clip)
        return try BeamSearch(network: network, tokens: tokens, options: options).run(encoded)
    }

    /// The first reading joins every phrase's best guess, the second every phrase's second, and so
    /// on. A phrase with fewer guesses repeats its last one.
    static func join(_ phrases: [[BeamSearch.Result]], limit: Int) -> [BeamSearch.Result] {
        let read = phrases.filter { !$0.isEmpty }
        let count = min(limit, read.map(\.count).max() ?? 0)
        return (0..<count).map { i in
            let parts = read.map { $0[min(i, $0.count - 1)] }
            return BeamSearch.Result(tokens: parts.flatMap(\.tokens), text: parts.map(\.text).joined(separator: " "),
                                     score: parts.map(\.score).reduce(0, +))
        }
    }
}

/// What the first reader needs to work with a second one.
public struct SecondReader: Sendable {
    /// Sentences each reader proposes, and the first reader's share of the score. On 238 silent clips
    /// from three people this read 76% of words right, against
    /// 68% for the first reader alone.
    static let proposals = 10
    static let firstWeight: Float = 0.4

    let network: LipNetwork
    let tokens: TokenTable
    /// Turn a sentence into each reader's own word pieces. nil when it can't write the sentence.
    let encodeFirst: @Sendable (String) -> [Int]?
    let encodeSecond: @Sendable (String) -> [Int]?

    init(network: LipNetwork, tokens: TokenTable, encodeFirst: @escaping @Sendable (String) -> [Int]?,
         encodeSecond: @escaping @Sendable (String) -> [Int]?) {
        self.network = network
        self.tokens = tokens
        self.encodeFirst = encodeFirst
        self.encodeSecond = encodeSecond
    }

    /// nil when `first` isn't the vocabulary SilentType knows how to split sentences for.
    public init?(_ flare: FlareNetwork, first: TokenTable) {
        guard let pieces = PieceEncoder(tokens: first) else { return nil }
        let own = flare.vocabulary.encoder
        self.init(network: flare, tokens: flare.vocabulary.tokens, encodeFirst: { pieces.encode($0) }, encodeSecond: { own.encode($0) })
    }
}
