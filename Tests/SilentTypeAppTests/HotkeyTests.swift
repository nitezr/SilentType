import CoreGraphics
import SilentKit
import XCTest
@testable import SilentTypeApp

/// Sends made-up key events through the hotkey, the way the system would, and lists what it reports.
final class HotkeyTests: XCTestCase {
    private let rightOption: CGKeyCode = 61, rightCommand: CGKeyCode = 54, f5: CGKeyCode = 96, c: CGKeyCode = 8, one: CGKeyCode = 18
    private var log: [String] = []
    private var stamp: CGEventTimestamp = 1_000_000_000

    private func hotkey() -> Hotkey {
        let h = Hotkey()
        h.keyCode = Int64(rightOption)
        h.holds = [Int64(rightCommand): "email", Int64(f5): "list"]
        h.combos = ["short": KeyCombo(keyCode: Int(one), modifiers: KeyCombo.option, key: "1")]
        h.onPress = { self.log.append("press \($0 ?? "dictation")") }
        h.onRelease = { self.log.append("release \(String(format: "%.1f", $0))") }
        h.onCancel = { self.log.append("cancel") }
        h.onCombo = { self.log.append("combo \($0)") }
        return h
    }

    private func send(_ h: Hotkey, _ type: CGEventType, _ key: CGKeyCode, _ flags: CGEventFlags = []) throws {
        let e = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: type != .keyUp))
        e.flags = flags
        stamp += 500_000_000
        e.timestamp = stamp
        h.handle(type, e)
    }

    private func reported() -> [String] {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
        return log
    }

    func testTheDictationKeyAndAPromptKeyBothHold() throws {
        let h = hotkey()
        try send(h, .flagsChanged, rightOption, .maskAlternate)
        try send(h, .flagsChanged, rightOption)
        try send(h, .flagsChanged, rightCommand, .maskCommand)
        try send(h, .flagsChanged, rightCommand)
        XCTAssertEqual(reported(), ["press dictation", "release 0.5", "press email", "release 0.5"])
    }

    func testAPromptKeyUsedInAShortcutCancels() throws {
        let h = hotkey()
        try send(h, .flagsChanged, rightCommand, .maskCommand)
        try send(h, .keyDown, c, .maskCommand)
        try send(h, .flagsChanged, rightCommand)
        XCTAssertEqual(reported(), ["press email", "cancel"])
    }

    func testACombinationThatContainsTheDictationKeyReplacesIt() throws {
        let h = hotkey()
        try send(h, .flagsChanged, rightOption, .maskAlternate)
        try send(h, .keyDown, one, .maskAlternate)
        try send(h, .flagsChanged, rightOption)
        XCTAssertEqual(reported(), ["press dictation", "cancel", "combo short"])
    }

    func testAFunctionKeyHoldsOnItsOwnOnly() throws {
        let h = hotkey()
        try send(h, .keyDown, f5, .maskSecondaryFn)
        try send(h, .keyUp, f5, .maskSecondaryFn)
        try send(h, .keyDown, f5, [.maskSecondaryFn, .maskCommand])
        try send(h, .keyUp, f5, [.maskSecondaryFn, .maskCommand])
        XCTAssertEqual(reported(), ["press list", "release 0.5"])
    }

    func testASecondKeyWaitsForTheFirst() throws {
        let h = hotkey()
        try send(h, .flagsChanged, rightOption, .maskAlternate)
        try send(h, .flagsChanged, rightCommand, [.maskAlternate, .maskCommand])
        try send(h, .flagsChanged, rightCommand, .maskAlternate)
        try send(h, .flagsChanged, rightOption)
        XCTAssertEqual(reported(), ["press dictation", "release 1.5"])
    }
}
