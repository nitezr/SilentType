import Foundation

/// One recorded mouth clip and what was said. Frames are 96×96 8-bit grey, 25 per second.
public struct LipClip: Codable, Sendable, Identifiable {
    public var id: String
    public var date: Date
    public var frameCount: Int
    /// The final text (your correction if you fixed it, otherwise the cleaned speech transcript).
    public var label: String
    /// True when the clip was mouthed silently rather than spoken.
    public var silent: Bool
    /// The language spoken (BCP-47). nil in older clips, which were all English.
    public var language: String?
    /// True when the clip comes from reading practice, so the label is the exact sentence shown.
    public var practice: Bool?

    /// True when the lip model can learn from this clip (it reads English only for now).
    public var readable: Bool { Languages.lipsRead(language ?? Languages.english) }

    public static let side = 96
}

/// Progress towards silent mode, measured on clips the lip model didn't learn from.
public struct LipReadiness: Codable, Sendable, Equatable {
    public var date: Date
    public var clips: Int
    /// 0–1: share of words the lip model gets right by itself.
    public var wordAccuracy: Double
    public var adapter: Bool

    public init(date: Date, clips: Int, wordAccuracy: Double, adapter: Bool) {
        self.date = date
        self.clips = clips
        self.wordAccuracy = wordAccuracy
        self.adapter = adapter
    }
}

public struct LearningState: Codable, Sendable, Equatable {
    public var history: [LipReadiness] = []
    public var lastTrainedClipCount = 0
    public var adapterInstalled = false

    public init() {}
    public var latest: LipReadiness? { history.last }
}

/// Stores clips on disk: `LipClips/<id>.json` (label) + `<id>.gray` (raw frames).
public enum ClipStore {
    /// A clip too short or too long to learn from is skipped.
    public static let frameRange = 12...(25 * 20)

    @discardableResult
    public static func save(frames: [UInt8], frameCount: Int, label: String, silent: Bool, language: String? = nil, practice: Bool = false) -> LipClip? {
        let side = LipClip.side
        guard frameRange.contains(frameCount), frames.count == frameCount * side * side,
              !label.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let clip = LipClip(id: UUID().uuidString, date: Date(), frameCount: frameCount, label: label, silent: silent, language: language, practice: practice ? true : nil)
        do {
            try FileManager.default.createDirectory(at: Store.clipsFolder, withIntermediateDirectories: true)
            try Data(frames).write(to: framesURL(clip.id), options: .atomic)
            try Store.encoder.encode(clip).write(to: labelURL(clip.id), options: .atomic)
            return clip
        } catch { return nil }
    }

    /// Saves AirPods head motion recorded with a clip as `<id>.motion` (JSON).
    public static func saveMotion<T: Encodable>(_ samples: [T], for id: String) {
        guard !samples.isEmpty else { return }
        try? JSONEncoder().encode(samples).write(to: Store.clipsFolder.appendingPathComponent("\(id).motion"), options: .atomic)
    }

    public static func relabel(_ id: String, to label: String) {
        guard var clip = Store.load(LipClip.self, from: labelURL(id)) else { return }
        clip.label = label
        try? Store.encoder.encode(clip).write(to: labelURL(id), options: .atomic)
    }

    public static func delete(_ id: String) {
        for url in [framesURL(id), labelURL(id), Store.clipsFolder.appendingPathComponent("\(id).motion")] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func all() -> [LipClip] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Store.clipsFolder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { Store.load(LipClip.self, from: $0) }
            .sorted { $0.date < $1.date }
    }

    /// Clips that also have AirPods motion saved next to them.
    public static var motionCount: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: Store.clipsFolder.path)) ?? []).filter { $0.hasSuffix(".motion") }.count
    }

    public static func hasMotion(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: Store.clipsFolder.appendingPathComponent("\(id).motion").path)
    }

    public static func hasClip(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: Store.clipsFolder.appendingPathComponent("\(id).json").path)
    }

    public static var count: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: Store.clipsFolder.path)) ?? []).filter { $0.hasSuffix(".json") }.count
    }

    public static func frames(_ clip: LipClip) -> [UInt8]? {
        (try? Data(contentsOf: framesURL(clip.id))).map { [UInt8]($0) }
    }

    /// Size on disk in bytes.
    public static var bytes: Int {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Store.clipsFolder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    public static func deleteAll() {
        try? FileManager.default.removeItem(at: Store.clipsFolder)
        Learning.save(LearningState())
    }

    static func framesURL(_ id: String) -> URL { Store.clipsFolder.appendingPathComponent("\(id).gray") }
    static func labelURL(_ id: String) -> URL { Store.clipsFolder.appendingPathComponent("\(id).json") }
}

public enum Learning {
    /// Rough number of dictations most people need before silent mode is usable.
    public static let typicalClipsNeeded = 150

    public static func load() -> LearningState { Store.load(LearningState.self, from: Store.learningFile) ?? LearningState() }
    public static func save(_ s: LearningState) { try? Store.save(s, to: Store.learningFile) }

    /// Word accuracy: 1 − word error rate, floored at 0.
    public static func wordAccuracy(reference: String, hypothesis: String) -> Double {
        let r = words(reference), h = words(hypothesis)
        guard !r.isEmpty else { return h.isEmpty ? 1 : 0 }
        var prev = Array(0...h.count)
        for i in 1...r.count {
            var cur = [i] + Array(repeating: 0, count: h.count)
            for j in stride(from: 1, through: h.count, by: 1) {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return max(0, 1 - Double(prev[h.count]) / Double(r.count))
    }

    static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
