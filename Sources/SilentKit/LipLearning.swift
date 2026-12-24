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

    /// True when the label leaves out opening words, because the camera started after the microphone.
    public var startsLate: Bool?

    /// True when the lip model can learn from this clip: it's in a language the model reads (English
    /// for now) and its label makes sense.
    public var readable: Bool {
        Languages.lipsRead(language ?? Languages.english) && (practice == true || LabelCheck.trusted(label))
    }

    /// Set aside for scoring: the same quarter of real dictations and silent readings every time,
    /// picked by id. Sentences read aloud in practice are only for learning.
    public var heldOut: Bool {
        guard practice != true || silent else { return false }
        return id.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } >> 32 % 4 == 0
    }

    public static let side = 96
}

/// Progress towards silent mode, measured on clips the lip model didn't learn from.
public struct LipReadiness: Codable, Sendable, Equatable {
    public var date: Date
    public var clips: Int
    /// 0–1: share of words the lip model gets right by itself.
    public var wordAccuracy: Double
    public var adapter: Bool
    /// How many dictations this score was measured on. nil in older checks.
    public var tested: Int?

    public init(date: Date, clips: Int, wordAccuracy: Double, adapter: Bool, tested: Int? = nil) {
        self.date = date
        self.clips = clips
        self.wordAccuracy = wordAccuracy
        self.adapter = adapter
        self.tested = tested
    }
}

/// How well the lip model reads you when you make no sound, measured on silent practice.
public struct SilentCheck: Codable, Sendable, Equatable {
    /// Fewer readings than this say too little to show a score. Single sentences range from 0 to
    /// 100%, so on 5 of them the score is over 10 points off two times in five; on 20, one in eleven.
    public static let minimum = 20

    public var date: Date
    public var wordAccuracy: Double
    public var tested: Int

    public init(date: Date, wordAccuracy: Double, tested: Int) {
        self.date = date
        self.wordAccuracy = wordAccuracy
        self.tested = tested
    }
}

public struct LearningState: Codable, Sendable, Equatable {
    public var history: [LipReadiness] = []
    public var lastTrainedClipCount = 0
    public var adapterInstalled = false
    /// The tuned model learned from clips up to this date. nil for models installed before this was recorded.
    public var trainedThrough: Date?
    /// Which tuned model is installed (training.json's `version`), so a replacement is noticed.
    public var adapterVersion: String?
    /// How the last tuning went, whether or not its model was kept.
    public var lastTuning: TuningResult?
    /// When the last tuning began, even if it was stopped or failed.
    public var tuningStarted: Date?
    /// The installed model's last score on silent readings. Show `silentScore` instead: this one may
    /// come from too few of them.
    public var silentCheck: SilentCheck?

    public init() {}
    public var latest: LipReadiness? { history.last }
    /// The score on silent readings, once it's from enough of them to mean something.
    public var silentScore: SilentCheck? { silentCheck.flatMap { $0.tested >= SilentCheck.minimum ? $0 : nil } }
    /// The best measure of how silent mode would do: the score on silent readings, or on spoken ones until there is one.
    public var silentAccuracy: Double? { silentScore?.wordAccuracy ?? latest?.wordAccuracy }

    /// The clips a fair check may use: ones the installed tuned model never learned from.
    /// `clips` must be oldest first and readable by the lip model.
    public func unseen(_ clips: [LipClip]) -> [LipClip] {
        guard adapterInstalled else { return clips }
        if let trainedThrough { return clips.filter { $0.date > trainedThrough || $0.heldOut } }
        return Array(clips.dropFirst(lastTrainedClipCount))
    }

    /// Records the tuned model that is now installed. Returns false if nothing changed.
    public mutating func note(_ training: PersonalTraining?, installed: Bool) -> Bool {
        guard installed != adapterInstalled || (installed && training?.version != adapterVersion) else { return false }
        adapterInstalled = installed
        adapterVersion = installed ? training?.version : nil
        trainedThrough = installed ? training?.trainedThrough : nil
        lastTrainedClipCount = installed ? (training?.clips ?? 0) : 0
        // The old score belongs to the old model.
        silentCheck = nil
        if installed, let after = training?.silentAfter, let tested = training?.silentTest {
            silentCheck = SilentCheck(date: Date(), wordAccuracy: after, tested: tested)
        }
        if installed, let training {
            history.append(LipReadiness(date: Date(), clips: training.clips, wordAccuracy: training.after,
                                        adapter: true, tested: training.test))
        }
        return true
    }
}

/// One tuning, scored on real dictations none of the compared models learned from.
public struct TuningResult: Codable, Sendable, Equatable {
    public var date: Date
    /// Dictations it learned from, and sentences every model was scored on.
    public var learnedFrom: Int
    public var sentences: Int
    public var general: Double
    public var tuned: Double
    /// The model in use before, on the sentences it hadn't learned from, next to the new one on those same sentences.
    public var previous: Double?
    public var tunedOnSame: Double?
    /// The same comparison on silent readings. nil when there were too few.
    public var silent: SilentScores?
    /// False when the new model wasn't better, so the one in use was kept.
    public var kept: Bool

    public struct SilentScores: Codable, Sendable, Equatable {
        public var sentences: Int
        public var general: Double
        public var tuned: Double
        /// The model in use before.
        public var previous: Double?

        public init(sentences: Int, general: Double, tuned: Double, previous: Double? = nil) {
            self.sentences = sentences
            self.general = general
            self.tuned = tuned
            self.previous = previous
        }
    }

    public init(date: Date, learnedFrom: Int, sentences: Int, general: Double, tuned: Double, previous: Double? = nil,
                tunedOnSame: Double? = nil, silent: SilentScores? = nil) {
        self.date = date
        self.learnedFrom = learnedFrom
        self.sentences = sentences
        self.general = general
        self.tuned = tuned
        self.previous = previous
        self.tunedOnSame = tunedOnSame
        // A tie with the general model isn't worth switching for; a tie with the last tuned one is,
        // because the new one has seen more of you.
        // It must not read you worse in silence either, since that's what it's for.
        self.silent = silent
        kept = tuned > general && (tunedOnSame ?? 1) >= (previous ?? 0)
            && silent.map { $0.tuned >= max($0.general, $0.previous ?? 0) } ?? true
    }
}

/// Which clips a tuning learns from and which it is scored on.
public struct TuningPlan: Sendable {
    public static let minimumTraining = 20
    public static let minimumTest = 5

    public var train: [LipClip]
    public var test: [LipClip]
    /// Silent readings set aside, scored separately from the spoken ones.
    public var silentTest: [LipClip]
    public var ready: Bool { train.count >= Self.minimumTraining && test.count >= Self.minimumTest }

    /// `clips` oldest first. One in four real dictations is set aside for good, so no model tuned in
    /// the app ever learns from it, and so is one in four silent readings. Sentences read aloud in
    /// practice are only for learning.
    public init(clips: [LipClip]) {
        let usable = clips.filter { $0.readable && $0.frameCount <= 512 }
        let aside = usable.filter(\.heldOut)
        test = aside.filter { !$0.silent }
        silentTest = aside.filter(\.silent)
        let asked = Set(aside.map { Learning.words($0.label) })
        train = usable.filter { !$0.heldOut && !asked.contains(Learning.words($0.label)) }
    }
}

/// Personal/training.json, saved next to a tuned model.
public struct PersonalTraining: Codable, Sendable, Equatable {
    /// Share of words right before and after tuning, on sentences the scored model never trained on.
    public var before: Double
    public var after: Double
    public var train: Int
    public var test: Int
    /// Clips collected when it was trained. Older files only have train and test, which add up to it.
    public var total: Int?
    public var trainedThrough: Date?
    public var version: String?
    /// The new model's score on silent readings, and how many. nil when there were too few.
    public var silentAfter: Double?
    public var silentTest: Int?

    public var clips: Int { total ?? train + test }

    public init(before: Double, after: Double, train: Int, test: Int, total: Int? = nil, trainedThrough: Date? = nil, version: String? = nil,
                silentAfter: Double? = nil, silentTest: Int? = nil) {
        self.silentAfter = silentAfter
        self.silentTest = silentTest
        self.before = before
        self.after = after
        self.train = train
        self.test = test
        self.total = total
        self.trainedThrough = trainedThrough
        self.version = version
    }

    public static func load(from folder: URL) -> PersonalTraining? {
        Store.load(PersonalTraining.self, from: folder.appendingPathComponent("training.json"))
    }

    public func save(in folder: URL) throws { try Store.save(self, to: folder.appendingPathComponent("training.json")) }
}

/// Stores clips on disk: `LipClips/<id>.json` (label) + `<id>.gray` (raw mouth frames), and
/// `<id>.face` (the whole face in the same frames) while the second lip reader is on.
public enum ClipStore {
    /// A clip too short or too long to learn from is skipped.
    public static let frameRange = 12...(25 * 20)

    @discardableResult
    public static func save(frames: [UInt8], frameCount: Int, label: String, silent: Bool, language: String? = nil, practice: Bool = false,
                            startsLate: Bool = false, face: [UInt8]? = nil) -> LipClip? {
        let side = LipClip.side
        guard frameRange.contains(frameCount), frames.count == frameCount * side * side,
              !label.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var clip = LipClip(id: UUID().uuidString, date: Date(), frameCount: frameCount, label: label, silent: silent, language: language, practice: practice ? true : nil)
        if startsLate { clip.startsLate = true }
        if silent && practice {
            // Sessions are short, so set aside exactly every fourth reading rather than leave it to chance.
            let aside = all().filter { $0.silent && $0.practice == true }.count % 4 == 3
            while clip.heldOut != aside { clip.id = UUID().uuidString }
        }
        do {
            try FileManager.default.createDirectory(at: Store.clipsFolder, withIntermediateDirectories: true)
            try Data(frames).write(to: framesURL(clip.id), options: .atomic)
            if let face, face.count == frames.count { try Data(face).write(to: faceURL(clip.id), options: .atomic) }
            try Store.encoder.encode(clip).write(to: labelURL(clip.id), options: .atomic)
            return clip
        } catch { return nil }
    }

    public static func relabel(_ id: String, to label: String) {
        // The full sentence has words this clip's video doesn't show.
        guard var clip = Store.load(LipClip.self, from: labelURL(id)), clip.startsLate != true else { return }
        clip.label = label
        try? Store.encoder.encode(clip).write(to: labelURL(id), options: .atomic)
    }

    /// Fixes one word in the label and leaves the rest as it was said.
    public static func fix(_ from: String, to: String, in id: String) {
        guard var clip = Store.load(LipClip.self, from: labelURL(id)) else { return }
        clip.label = clip.label.replacingOccurrences(of: "\\b\(NSRegularExpression.escapedPattern(for: from))\\b",
                                                     with: NSRegularExpression.escapedTemplate(for: to),
                                                     options: [.regularExpression, .caseInsensitive])
        try? Store.encoder.encode(clip).write(to: labelURL(id), options: .atomic)
    }

    public static func delete(_ id: String) {
        // Earlier versions could save AirPods motion next to a clip; it goes with the clip.
        for url in [framesURL(id), faceURL(id), labelURL(id), Store.clipsFolder.appendingPathComponent("\(id).motion")] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func all() -> [LipClip] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Store.clipsFolder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { Store.load(LipClip.self, from: $0) }
            .sorted { $0.date < $1.date }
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

    /// The whole face in each frame. nil for clips saved without the second lip reader.
    public static func face(_ clip: LipClip) -> [UInt8]? {
        (try? Data(contentsOf: faceURL(clip.id))).map { [UInt8]($0) }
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
    static func faceURL(_ id: String) -> URL { Store.clipsFolder.appendingPathComponent("\(id).face") }
    static func labelURL(_ id: String) -> URL { Store.clipsFolder.appendingPathComponent("\(id).json") }
}

public enum Learning {
    /// A tuned model needs this many new dictations before it can be checked fairly.
    public static let newClipsToCheck = 5

    public static func load() -> LearningState { Store.load(LearningState.self, from: Store.learningFile) ?? LearningState() }
    public static func save(_ s: LearningState) { try? Store.save(s, to: Store.learningFile) }

    /// Word accuracy: 1 − word error rate, floored at 0.
    public static func wordAccuracy(reference: String, hypothesis: String) -> Double {
        let r = words(reference)
        guard !r.isEmpty else { return words(hypothesis).isEmpty ? 1 : 0 }
        return max(0, 1 - Double(wordErrors(reference: reference, hypothesis: hypothesis)) / Double(r.count))
    }

    /// How many words are wrong, left out or added.
    public static func wordErrors(reference: String, hypothesis: String) -> Int {
        let r = words(reference), h = words(hypothesis)
        guard !r.isEmpty else { return h.count }
        var prev = Array(0...h.count)
        for i in 1...r.count {
            var cur = [i] + Array(repeating: 0, count: h.count)
            for j in stride(from: 1, through: h.count, by: 1) {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[h.count]
    }

    public static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
