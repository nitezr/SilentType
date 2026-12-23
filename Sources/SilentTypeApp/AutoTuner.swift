import Foundation
import IOKit.ps
import SilentKit

/// Starts the daily tuning when it's due. The rules are in SilentKit's AutoTuning.
@MainActor
final class AutoTuner {
    private let engine: DictationEngine
    private var timer: Timer?

    init(engine: DictationEngine) { self.engine = engine }

    func start() {
        // Test copies run outside an .app and share your data, so they never tune on their own.
        let seconds = ProcessInfo.processInfo.environment["SILENTTYPE_AUTO_TUNE_EVERY"].flatMap(TimeInterval.init)
        guard seconds != nil || Bundle.main.bundleURL.pathExtension == "app" else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: seconds ?? 5 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer.tolerance = timer.timeInterval / 10
        self.timer = timer
    }

    private func check() {
        guard engine.tuning == nil, engine.lipModelReady, engine.autoTuning == .ready else { return }
        engine.tuneLips()
    }
}

extension DictationEngine {
    /// Whether the daily tuning can start now, or what it's waiting for.
    var autoTuning: AutoTuning.Status {
        AutoTuning.status(enabled: settings.autoTune && settings.learnLips, state: learning, clips: ClipStore.all,
                          pluggedIn: Self.pluggedIn, lastUsed: isIdle && !shortcutsPaused && !checkingLips ? startedAt : nil)
    }

    /// Always true on Macs without a battery.
    private static var pluggedIn: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return source as String == kIOPMACPowerKey
    }
}
