import AppKit
import SilentKit

/// Watches the dictation key system-wide and reports presses and releases; the engine decides
/// what they mean (hold to talk, or tap to start and stop). Esc cancels. Pressing any other key while holding it means you were using a shortcut, so that
/// cancels quietly too. Needs Input Monitoring permission.
final class Hotkey {
    var onPress: (() -> Void)?
    /// Called with how long the key was held, measured from the key events themselves, so a
    /// busy main thread (camera warming up) can't turn a quick tap into a hold.
    var onRelease: ((TimeInterval) -> Void)?
    var onCancel: (() -> Void)?
    /// Esc, at any time (used to cancel a tap-to-talk dictation).
    var onEscape: (() -> Void)?
    /// The paste-last shortcut (⌥⇧V by default).
    var onRepaste: (() -> Void)?
    /// The dictate-without-cleanup shortcut.
    var onRaw: (() -> Void)?

    /// Other press-to-start shortcuts (second language, prompts), reported by id.
    var onCombo: ((String) -> Void)?

    var pasteLast: KeyCombo?
    var raw: KeyCombo?
    var combos: [String: KeyCombo] = [:]
    /// True while the user records a new shortcut in Settings, so keys aren't acted on.
    var suspended = false {
        // The key's release isn't seen while suspended, so don't come back believing it's still down.
        didSet { if suspended { held = false } }
    }

    /// The key code to watch; nil turns the dictation key off (custom key not recorded yet).
    var keyCode: Int64? = 61
    private(set) var isRunning = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var held = false
    private var pressedStamp: CGEventTimestamp = 0

    private func holdDuration(until event: CGEvent) -> TimeInterval {
        let ns = event.timestamp &- pressedStamp
        return pressedStamp == 0 || event.timestamp < pressedStamp ? 0 : Double(ns) / 1_000_000_000
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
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
            guard !suspended else { return }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard let keyCode, code == keyCode, let flag = Self.flag(for: code) else { return }
            let down = event.flags.contains(flag)
            if down && !held {
                held = true
                pressedStamp = event.timestamp
                DispatchQueue.main.async { self.onPress?() }
            } else if !down && held {
                held = false
                let duration = holdDuration(until: event)
                DispatchQueue.main.async { self.onRelease?(duration) }
            }
        case .keyDown:
            guard !suspended else { return }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if code == 53 { DispatchQueue.main.async { self.onEscape?() } }
            // A custom non-modifier key (F13, F5…): key down starts, key up (below) finishes.
            if let keyCode, code == keyCode, Self.flag(for: code) == nil {
                if !repeated && !held {
                    held = true
                    pressedStamp = event.timestamp
                    DispatchQueue.main.async { self.onPress?() }
                }
                return
            }
            if !repeated, let c = pasteLast, Self.matches(c, code, event.flags) {
                DispatchQueue.main.async { self.onRepaste?() }
                return
            }
            if !repeated, let c = raw, Self.matches(c, code, event.flags) {
                DispatchQueue.main.async { self.onRaw?() }
                return
            }
            if !repeated, let id = combos.first(where: { Self.matches($0.value, code, event.flags) })?.key {
                DispatchQueue.main.async { self.onCombo?(id) }
                return
            }
            guard held else { return }
            held = false
            DispatchQueue.main.async { self.onCancel?() }
        case .keyUp:
            guard !suspended, held, let keyCode else { return }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard code == keyCode, Self.flag(for: code) == nil else { return }
            held = false
            let duration = holdDuration(until: event)
            DispatchQueue.main.async { self.onRelease?(duration) }
        default:
            break
        }
    }
}

extension Hotkey {
    static func modifiers(_ f: CGEventFlags) -> UInt {
        var m: UInt = 0
        if f.contains(.maskCommand) { m |= KeyCombo.command }
        if f.contains(.maskAlternate) { m |= KeyCombo.option }
        if f.contains(.maskControl) { m |= KeyCombo.control }
        if f.contains(.maskShift) { m |= KeyCombo.shift }
        return m
    }

    static func matches(_ c: KeyCombo, _ code: Int64, _ f: CGEventFlags) -> Bool {
        Int64(c.keyCode) == code && modifiers(f) == c.modifiers
    }
}

extension Hotkey {
    /// The modifier flag a modifier key sets, or nil for ordinary keys.
    static func flag(for code: Int64) -> CGEventFlags? {
        switch code {
        case 58, 61: return .maskAlternate
        case 54, 55: return .maskCommand
        case 56, 60: return .maskShift
        case 59, 62: return .maskControl
        case 63: return .maskSecondaryFn
        default: return nil
        }
    }
}
