import Foundation

/// Lip reading end to end: clip in, ranked readings out.
public final class LipReader: @unchecked Sendable {
    public let network: LipNetwork
    public let tokens: TokenTable
    public var options = BeamSearch.Options()

    public init(network: LipNetwork, tokens: TokenTable) {
        self.network = network
        self.tokens = tokens
    }

    static let minimumFrames = 8
    /// Clips longer than this many frames are read phrase by phrase.
    public var whole = PhraseSplitter.whole

    /// Best reading first; empty if the clip is too short or nothing could be read.
    public func read(_ clip: MouthClip) throws -> [BeamSearch.Result] {
        guard clip.frameCount > whole else { return try readWhole(clip, options: options) }
        let motion = PhraseSplitter.motion(clip)
        let phrases = PhraseSplitter.moving(PhraseSplitter.phrases(motion: motion, whole: whole), motion: motion)
        return Self.join(try phrases.map { try readWhole(clip.part($0), options: options) }, limit: options.results)
    }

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
