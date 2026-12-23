import Foundation

/// Splits a long clip into phrases at the moments your mouth is stillest.
///
/// The exported network takes 24 seconds at most and the decoder about 95 word pieces, so a longer
/// dictation has to be read in parts. Only then: cut into phrases of 4 to 12 seconds, 157 saved clips
/// read a little worse than whole (30 worse, 8 better), as the model uses the words around each word.
public enum PhraseSplitter {
    /// How long phrases may be, in frames.
    public struct Lengths: Sendable {
        /// Clips up to this long are read whole.
        public var whole: Int
        /// A phrase is cut between these many frames after it starts.
        var earliest: Int
        var latest: Int

        /// For the text that's typed: whole up to 20 s, then phrases of 10 to 20 s.
        public static let final = Lengths(whole: 500, earliest: 250, latest: 500)
        /// For live words, where a quick answer matters more: whole up to 8 s, then 4 to 12 s.
        public static let live = Lengths(whole: 200, earliest: 100, latest: 300)
    }

    /// The last phrase is never shorter than this (2 s), so it has some context.
    static let shortestEnd = 50
    /// Motion is averaged over this many frames on each side (0.3 s in all), so a pause wins over
    /// the instant between two lip movements.
    static let reach = 4

    /// How much the picture changes at each frame. The first frame has nothing to compare with.
    static func motion(_ clip: MouthClip) -> [Float] {
        let size = MouthClip.side * MouthClip.side
        var out = [Float](repeating: 0, count: clip.frameCount)
        clip.pixels.withUnsafeBufferPointer { p in
            for i in stride(from: 1, to: clip.frameCount, by: 1) {
                let now = i * size, before = now - size
                var sum: Float = 0
                // Every third pixel is plenty to tell moving from still.
                for k in stride(from: 0, to: size, by: 3) { sum += abs(p[now + k] - p[before + k]) }
                out[i] = sum / Float(size / 3)
            }
        }
        return out
    }

    static func smooth(_ values: [Float]) -> [Float] {
        values.indices.map { i in
            let near = values[max(0, i - reach)...min(values.count - 1, i + reach)]
            return near.reduce(0, +) / Float(near.count)
        }
    }

    /// Consecutive ranges that cover every frame.
    static func phrases(motion: [Float], lengths: Lengths = .final) -> [Range<Int>] {
        let calm = smooth(motion)
        var out: [Range<Int>] = []
        var start = 0
        while calm.count - start > max(lengths.whole, lengths.earliest + shortestEnd) {
            let window = (start + lengths.earliest)...min(start + lengths.latest, calm.count - shortestEnd)
            let stillest = window.min { calm[$0] < calm[$1] }!
            // Cut in the middle of that pause, so both phrases keep a little of it.
            var from = stillest, to = stillest
            while from > window.lowerBound, calm[from - 1] <= calm[stillest] * 1.2 { from -= 1 }
            while to < window.upperBound, calm[to + 1] <= calm[stillest] * 1.2 { to += 1 }
            let cut = (from + to) / 2
            out.append(start..<cut)
            start = cut
        }
        out.append(start..<calm.count)
        return out
    }

    /// Leaves out phrases in which the mouth hardly moved, such as a long pause to think. A lip
    /// reader shown a still mouth makes words up.
    static func moving(_ phrases: [Range<Int>], motion: [Float]) -> [Range<Int>] {
        guard phrases.count > 1 else { return phrases }
        let calm = smooth(motion)
        let peaks = phrases.map { calm[$0].max() ?? 0 }
        let strongest = peaks.max() ?? 0
        return zip(phrases, peaks).filter { $0.1 >= strongest * 0.2 }.map(\.0)
    }
}

extension MouthClip {
    func part(_ range: Range<Int>) -> MouthClip {
        guard range != 0..<frameCount else { return self }
        let size = Self.side * Self.side
        let part = (range.lowerBound * size)..<(range.upperBound * size)
        return MouthClip(pixels: Array(pixels[part]), face: face.map { Array($0[part]) }, frameCount: range.count)
    }
}

/// Your words so far while you're still mouthing them. Finished phrases are remembered, so each
/// update only reads the newest one.
public struct LipDraft: Sendable {
    private var finished: [Range<Int>: String] = [:]
    public init() {}

    /// Reads everything in `clip`, which holds all frames since you started.
    public mutating func update(_ clip: MouthClip, reader: LipReader) throws -> String {
        guard clip.frameCount >= LipReader.minimumFrames else { return "" }
        // A narrow search: quick, and the final text is read again with the full one.
        var options = reader.options
        options.beamWidth = 3
        options.candidatesPerBeam = 6
        options.results = 1
        let motion = PhraseSplitter.motion(clip)
        let all = PhraseSplitter.phrases(motion: motion, lengths: .live)
        var kept: [Range<Int>: String] = [:]
        var words: [String] = []
        for range in PhraseSplitter.moving(all, motion: motion) {
            let text = try finished[range] ?? (reader.readWhole(clip.part(range), options: options).first?.text ?? "")
            if range != all.last { kept[range] = text }
            if !text.isEmpty { words.append(text) }
        }
        finished = kept
        return words.joined(separator: " ")
    }
}
