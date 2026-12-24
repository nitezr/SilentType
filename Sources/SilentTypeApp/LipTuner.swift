import Foundation
import LipReader
import SilentKit

/// Where a running tuning is, for the Lip learning page.
struct TuningProgress: Equatable, Sendable {
    var step: String
    /// 0–1 over the whole tuning.
    var done: Double
}

/// Tunes the lip model to you, on this Mac: learns from your saved dictations, then compares the
/// general model, the one in use and the new one on sentences set aside for scoring, and installs
/// the new one only if it reads you better.
enum LipTuner {
    enum Problem: LocalizedError {
        case notEnough
        case unsupported
        var errorDescription: String? {
            switch self {
            case .notEnough: return "Tuning needs a few more dictations first."
            case .unsupported: return "This lip model can't be tuned. Remove it in Models and download it again."
            }
        }
    }

    static let rounds = 5

    /// Runs off the main thread. `busy` is true while you dictate: tuning waits so dictation stays quick.
    static func run(folder: URL, state: LearningState, busy: @escaping @Sendable () async -> Bool,
                    progress: @escaping @Sendable (TuningProgress) -> Void) async throws -> TuningResult {
        let clips = ClipStore.all().filter(\.readable)
        let plan = TuningPlan(clips: clips)
        guard plan.ready, let last = clips.last else { throw Problem.notEnough }

        func pause() async throws {
            try Task.checkCancellation()
            while await busy() { try await Task.sleep(for: .milliseconds(300)) }
        }
        func report(_ step: String, _ part: Double, _ from: Double, _ to: Double) {
            progress(TuningProgress(step: step, done: from + (to - from) * part))
        }

        // 1. How well the general model and the one in use read the sentences set aside.
        // Each network is let go once it has been scored, so its memory is free while learning.
        var general: CoreMLLipNetwork? = try CoreMLLipNetwork(folder: folder)
        guard let pieces = general.flatMap({ PieceEncoder(tokens: $0.tokens) }) else { throw Problem.unsupported }
        func score(_ network: CoreMLLipNetwork, _ test: [LipClip], _ step: String, _ from: Double, _ to: Double) async throws -> [String: Double] {
            let reader = LipReader(network: network, tokens: network.tokens)
            var scores: [String: Double] = [:]
            for (i, clip) in test.enumerated() {
                try await pause()
                report(step, Double(i) / Double(test.count), from, to)
                autoreleasepool {
                    guard let frames = ClipStore.frames(clip), let input = ClipBuilder.clip(fromStored: frames, count: clip.frameCount) else { return }
                    let best = (try? reader.read(input))?.first?.text ?? ""
                    scores[clip.id] = Learning.wordAccuracy(reference: clip.label, hypothesis: best)
                }
            }
            return scores
        }
        let silent = plan.silentTest.count >= TuningPlan.minimumTest ? plan.silentTest : []
        let tests = plan.test + silent
        let generalScores = try await score(general!, tests, "Checking the general model", 0, 0.1)
        general = nil

        var previousScores: [String: Double]?
        let personal = DictationEngine.personalFolder()
        // A model tuned outside the app may have learned from some of these, so skip those sentences.
        let fair = state.unseen(clips).filter { clip in tests.contains { $0.id == clip.id } }
        if let personal, fair.filter({ !$0.silent }).count >= TuningPlan.minimumTest {
            let current = try CoreMLLipNetwork(folder: folder, personalEncoder: personal)
            previousScores = try await score(current, fair, "Checking the model in use", 0.1, 0.2)
        }

        // 2. Learn.
        let trainer = try LipTrainer(folder: folder)
        var samples: [LipTrainer.Sample] = []
        for (i, clip) in plan.train.enumerated() {
            try await pause()
            report("Watching your dictations", Double(i) / Double(plan.train.count), 0.2, 0.35)
            autoreleasepool {
                guard let frames = ClipStore.frames(clip), let input = ClipBuilder.clip(fromStored: frames, count: clip.frameCount),
                      let tokens = pieces.encode(clip.label), let sample = try? trainer.sample(input, tokens: tokens) else { return }
                samples.append(sample)
            }
        }
        trainer.finishSampling()
        guard samples.count >= TuningPlan.minimumTraining else { throw Problem.notEnough }
        var random = SeededRandom(seed: 1)
        let total = rounds * samples.count
        for round in 0..<rounds {
            for (i, k) in samples.indices.shuffled(using: &random).enumerated() {
                try await pause()
                report("Learning your lips, round \(round + 1) of \(rounds)", Double(round * samples.count + i) / Double(total), 0.35, 0.9)
                try autoreleasepool { _ = try trainer.learn(samples[k].blinking(using: &random)) }
            }
        }

        // 3. Score the new model the way the app will run it.
        let files = FileManager.default
        let staging = Store.modelsFolder.appendingPathComponent("Personal.new", isDirectory: true)
        try? files.removeItem(at: staging)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        try trainer.save(to: staging.appendingPathComponent("LipEncoder.mlmodelc"))
        trainer.forgetGraphs()
        // macOS keeps a prepared copy of the model it loads here. The app loads the new model from its
        // final place, so this copy is never used again.
        let copies = ModelCache.copies()
        var tuned: CoreMLLipNetwork? = try CoreMLLipNetwork(folder: folder, personalEncoder: staging)
        let extra = ModelCache.copies().subtracting(copies)
        defer { ModelCache.remove(extra) }
        let tunedScores = try await score(tuned!, tests, "Checking the new model", 0.9, 1)
        tuned = nil

        /// The average over the clips of `test` that were scored.
        func mean(_ scores: [String: Double], _ test: [LipClip]) -> Double {
            let found = test.compactMap { scores[$0.id] }
            return found.isEmpty ? 0 : found.reduce(0, +) / Double(found.count)
        }
        let spokenBefore = fair.filter { !$0.silent }
        // Compare silent readings with the model in use only if it's fair on all of them.
        let silentBefore = previousScores.flatMap { scores in silent.allSatisfy { scores[$0.id] != nil } ? mean(scores, silent) : nil }
        let silentScores = silent.isEmpty ? nil : TuningResult.SilentScores(sentences: silent.count, general: mean(generalScores, silent),
                                                                           tuned: mean(tunedScores, silent), previous: silentBefore)
        let result = TuningResult(date: Date(), learnedFrom: samples.count, sentences: plan.test.count,
                                  general: mean(generalScores, plan.test), tuned: mean(tunedScores, plan.test),
                                  previous: previousScores.map { mean($0, spokenBefore) },
                                  tunedOnSame: previousScores.map { _ in mean(tunedScores, spokenBefore) }, silent: silentScores)
        guard result.kept else { return result }

        // 4. Swap it in.
        try PersonalTraining(before: result.general, after: result.tuned, train: samples.count, test: plan.test.count,
                             total: clips.count, trainedThrough: last.date, version: UUID().uuidString,
                             silentAfter: silentScores?.tuned, silentTest: silentScores?.sentences).save(in: staging)
        try Task.checkCancellation()
        let home = Store.modelsFolder.appendingPathComponent("Personal", isDirectory: true)
        if files.fileExists(atPath: home.path) {
            _ = try files.replaceItemAt(home, withItemAt: staging)
        } else {
            try files.moveItem(at: staging, to: home)
        }
        return result
    }
}
