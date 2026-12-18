import AppKit
import SilentKit

/// Watches the dictation key system-wide and reports presses and releases; the engine decides
/// what they mean (hold to talk, or tap to start and stop). Esc cancels. Pressing any other key while holding it means you were using a shortcut, so that
/// cancels quietly too. Needs Input Monitoring permission.
final class Hotkey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Esc, at any time (used to cancel a tap-to-talk dictation).
    var onEscape: (() -> Void)?
    /// ⌥⇧V: paste the last dictation again.
    var onRepaste: (() -> Void)?

    var key: DictationKey = .rightOption
    private(set) var isRunning = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var held = false

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, info in
                if let info { Unmanaged<Hotkey>.fromOpaque(info).takeUnretainedValue().handle(type, event) }
                return Unmanaged.passUnretained(event)
            },
            userInfo: me
        ) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        tap = nil
        source = nil
        isRunning = false
        held = false
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard code == key.keyCode else { return }
            let down = event.flags.contains(key.flag)
            if down && !held {
                held = true
                DispatchQueue.main.async { self.onPress?() }
            } else if !down && held {
                held = false
                DispatchQueue.main.async { self.onRelease?() }
            }
        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if code == 53 { DispatchQueue.main.async { self.onEscape?() } }
            if code == 9, event.flags.contains(.maskAlternate), event.flags.contains(.maskShift),
               !event.flags.contains(.maskCommand), !event.flags.contains(.maskControl) {
                DispatchQueue.main.async { self.onRepaste?() }
            }
            guard held else { return }
            held = false
            DispatchQueue.main.async { self.onCancel?() }
        default:
            break
        }
    }
}

extension DictationKey {
    var keyCode: Int64 {
        switch self {
        case .rightOption: return 61
        case .leftOption: return 58
        case .rightCommand: return 54
        case .function: return 63
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .rightOption, .leftOption: return .maskAlternate
        case .rightCommand: return .maskCommand
        case .function: return .maskSecondaryFn
        }
    }
}
