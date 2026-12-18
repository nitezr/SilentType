import Foundation

/// A clip of mouth crops ready for the encoder: `frameCount` frames of 88×88 normalised grey
/// pixels, row-major, at 25 frames per second.
public struct MouthClip: Sendable {
    public static let side = 88
    public static let framesPerSecond = 25.0

    public let pixels: [Float]
    public let frameCount: Int

    public init(pixels: [Float], frameCount: Int) {
        precondition(pixels.count == frameCount * Self.side * Self.side, "clip size mismatch")
        self.pixels = pixels
        self.frameCount = frameCount
    }

    public var duration: Double { Double(frameCount) / Self.framesPerSecond }
}

/// What the encoder returns: CTC log-probabilities per frame, plus an opaque memory handle the
/// decoder reads.
public struct EncodedClip: @unchecked Sendable {
    public let frames: Int
    public let vocab: Int
    public let ctc: [Float]
    public let memory: AnyObject?

    public init(frames: Int, vocab: Int, ctc: [Float], memory: AnyObject?) {
        self.frames = frames
        self.vocab = vocab
        self.ctc = ctc
        self.memory = memory
    }
}

/// The two networks behind lip reading. `CoreMLLipNetwork` is the real one; tests use a fake.
public protocol LipNetwork: Sendable {
    func encode(_ clip: MouthClip) throws -> EncodedClip
    /// Log-probabilities of the next token after each prefix, one row of `vocab` per prefix.
    func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]]
}
