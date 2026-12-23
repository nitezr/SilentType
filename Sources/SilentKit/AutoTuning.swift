import Foundation

/// Decides when the lip model tunes itself: once a day, if there's something new to learn from,
/// while the Mac is plugged in and you aren't dictating.
public enum AutoTuning {
    public static let interval: TimeInterval = 24 * 60 * 60
    /// How long you must have been done dictating before it starts.
    public static let quiet: TimeInterval = 10 * 60

    public enum Status: Equatable, Sendable {
        case off
        /// Tuned (or tried) less than a day ago.
        case waiting(until: Date)
        case needsDictations
        case nothingNew
        case needsPower
        case inUse
        case ready
    }

    /// `clips` is only read when a tuning is due, oldest first. `lastUsed` is nil while SilentType is in use.
    public static func status(enabled: Bool, state: LearningState, clips: () -> [LipClip], pluggedIn: Bool,
                              lastUsed: Date?, now: Date = Date()) -> Status {
        guard enabled else { return .off }
        // A stopped or failed tuning counts too, so it isn't tried again and again.
        if let last = state.tuningStarted ?? state.lastTuning?.date {
            let next = last.addingTimeInterval(interval)
            // A date in the future means the clock was changed; don't wait for it.
            if now < next, last <= now { return .waiting(until: next) }
        }
        let plan = TuningPlan(clips: clips())
        guard plan.ready else { return .needsDictations }
        if let learned = state.learnedThrough, !plan.train.contains(where: { $0.date > learned }) { return .nothingNew }
        guard pluggedIn else { return .needsPower }
        guard let lastUsed, now.timeIntervalSince(lastUsed) >= quiet else { return .inUse }
        return .ready
    }
}

extension LearningState {
    /// Clips up to here were in the last finished tuning, whether or not its model was kept.
    var learnedThrough: Date? {
        guard let finished = lastTuning?.date else { return trainedThrough }
        // Clips saved while it ran came too late for it.
        if let tuningStarted, tuningStarted <= finished { return tuningStarted }
        return finished
    }
}
