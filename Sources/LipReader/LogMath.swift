import Foundation

/// Log-domain helpers. Scores are natural-log probabilities; `-.infinity` means impossible.
enum LogMath {
    static let zero = -Float.infinity

    @inline(__always)
    static func add(_ a: Float, _ b: Float) -> Float {
        if a == zero { return b }
        if b == zero { return a }
        let hi = max(a, b)
        return hi + log1p(exp(-abs(a - b)))
    }
}
