import Foundation

/// One AirPods head-motion sample as saved in `<id>.motion`.
public struct MotionSample: Codable, Sendable {
    public var t: Double
    public var pitch, roll, yaw: Double
    public var rx, ry, rz: Double
    public var ax, ay, az: Double

    public init(t: Double, pitch: Double = 0, roll: Double = 0, yaw: Double = 0,
                rx: Double = 0, ry: Double = 0, rz: Double = 0, ax: Double = 0, ay: Double = 0, az: Double = 0) {
        self.t = t; self.pitch = pitch; self.roll = roll; self.yaw = yaw
        self.rx = rx; self.ry = ry; self.rz = rz; self.ax = ax; self.ay = ay; self.az = az
    }
}

/// How many words AirPods motion alone gets right, measured the same way as lips: only on the
/// dictations set aside for scoring (`LipClip.heldOut`), never on ones it compared against.
///
/// There is no motion reader yet, so this is the simplest one possible: each set-aside dictation
/// gets the sentence of the most similar saved motion. `chance` is what a random saved sentence
/// scores, so the two together show whether motion carries words at all.
public struct MotionScore: Sendable, Equatable {
    /// Below this many set-aside dictations with motion, a score would mostly be luck.
    public static let minimumSetAside = 20

    public var withMotion: Int
    public var setAside: Int
    /// 0–1, nil while there are fewer than `minimumSetAside` set-aside dictations.
    public var motionOnly: Double?
    public var chance: Double?

    public var enough: Bool { motionOnly != nil }

    public init(withMotion: Int, setAside: Int, motionOnly: Double? = nil, chance: Double? = nil) {
        self.withMotion = withMotion
        self.setAside = setAside
        self.motionOnly = motionOnly
        self.chance = chance
    }

    /// Scores the saved clips. Reads only the small `.motion` files; a few seconds at most.
    public static func measure() -> MotionScore {
        let items: [(clip: LipClip, motion: [MotionSample])] = ClipStore.all().compactMap { clip in
            guard clip.readable, let m = ClipStore.motion(clip.id), m.count >= 20 else { return nil }
            return (clip, m)
        }
        return measure(items)
    }

    public static func measure(_ items: [(clip: LipClip, motion: [MotionSample])]) -> MotionScore {
        let test = items.filter { $0.clip.heldOut }
        let reference = items.filter { !$0.clip.heldOut }
        var score = MotionScore(withMotion: items.count, setAside: test.count)
        guard test.count >= minimumSetAside, !reference.isEmpty else { return score }
        let refFeatures = reference.map { features($0.motion) }
        var right = 0.0, random = 0.0
        for item in test {
            let f = features(item.motion)
            var best = (distance: Double.infinity, index: 0)
            for (i, r) in refFeatures.enumerated() {
                let d = dtw(f, r)
                if d < best.distance { best = (d, i) }
            }
            right += Learning.wordAccuracy(reference: item.clip.label, hypothesis: reference[best.index].clip.label)
            random += reference.map { Learning.wordAccuracy(reference: item.clip.label, hypothesis: $0.clip.label) }
                .reduce(0, +) / Double(reference.count)
        }
        score.motionOnly = right / Double(test.count)
        score.chance = random / Double(test.count)
        return score
    }

    /// Rotation rate and acceleration at 25 per second, with slow drift taken out, head turns
    /// (rotation above 0.6 rad/s) blanked, and each channel scaled to unit spread.
    static func features(_ samples: [MotionSample]) -> [[Double]] {
        guard let first = samples.first?.t, let last = samples.last?.t, last > first else { return [] }
        let n = max(2, Int((last - first) * 25))
        var rows: [[Double]] = []
        rows.reserveCapacity(n)
        var j = 0
        for k in 0..<n {
            let t = first + Double(k) / 25
            while j + 1 < samples.count, samples[j + 1].t <= t { j += 1 }
            let s = samples[j]
            rows.append([s.rx, s.ry, s.rz, s.ax, s.ay, s.az])
        }
        var out = rows
        let w = 5
        for c in 0..<6 {
            for k in 0..<n {
                let lo = max(0, k - w), hi = min(n - 1, k + w)
                var sum = 0.0
                for i in lo...hi { sum += rows[i][c] }
                out[k][c] = rows[k][c] - sum / Double(hi - lo + 1)
            }
        }
        for k in 0..<n where (rows[k][0] * rows[k][0] + rows[k][1] * rows[k][1] + rows[k][2] * rows[k][2]).squareRoot() > 0.6 {
            out[k] = [0, 0, 0, 0, 0, 0]
        }
        for c in 0..<6 {
            let mean = out.reduce(0) { $0 + $1[c] } / Double(n)
            let sd = (out.reduce(0) { $0 + ($1[c] - mean) * ($1[c] - mean) } / Double(n)).squareRoot() + 1e-6
            for k in 0..<n { out[k][c] = (out[k][c] - mean) / sd }
        }
        return out
    }

    /// Dynamic time warping distance, every other frame, within a band around the diagonal.
    static func dtw(_ a: [[Double]], _ b: [[Double]]) -> Double {
        let a = stride(from: 0, to: a.count, by: 2).map { a[$0] }
        let b = stride(from: 0, to: b.count, by: 2).map { b[$0] }
        let n = a.count, m = b.count
        guard n > 0, m > 0 else { return .infinity }
        let band = max(10, abs(n - m) + 5)
        var prev = [Double](repeating: .infinity, count: m + 1)
        prev[0] = 0
        for i in 1...n {
            var cur = [Double](repeating: .infinity, count: m + 1)
            for j in max(1, i - band)...min(m, i + band) {
                var d = 0.0
                for c in 0..<a[i - 1].count { let x = a[i - 1][c] - b[j - 1][c]; d += x * x }
                cur[j] = d.squareRoot() + min(prev[j], cur[j - 1], prev[j - 1])
            }
            prev = cur
        }
        return prev[m] / Double(n + m)
    }
}

extension ClipStore {
    /// The AirPods motion saved with a clip, if any.
    public static func motion(_ id: String) -> [MotionSample]? {
        let url = Store.clipsFolder.appendingPathComponent("\(id).motion")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([MotionSample].self, from: data)
    }
}
