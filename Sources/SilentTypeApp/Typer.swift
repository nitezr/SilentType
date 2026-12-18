import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text at the cursor of the frontmost app by pasting it. The text stays on the clipboard.
enum Typer {
    /// macOS lets an app press keys for you only with Accessibility allowed.
    /// Accessibility is what lets an app post key presses. CGPreflightPostEventAccess can read false
    /// even with Accessibility on (it tracks a separate entry), so it must not block the paste.
    static var canPaste: Bool {
        guard AXIsProcessTrusted() else { return false }
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        return true
    }

    /// Returns false when it could only copy the text (no permission to press ⌘V).
    @discardableResult
    static func type(_ text: String) -> Bool {
        let board = NSPasteboard.general
        guard canPaste else {
            board.clearContents()
            board.setString(text, forType: .string)
            return false
        }
        board.clearContents()
        board.setString(text, forType: .string)
        // The text stays on the clipboard, so ⌘V always works if an app ignores the paste.

        // Press ⌘V the way a keyboard does: ⌘ down, V down, V up, ⌘ up, a few ms apart.
        // Chat apps built on web views (Claude, Slack, Discord) miss a ⌘V that has no real ⌘ press.
        let source = CGEventSource(stateID: .hidSystemState)
        func key(_ code: Int, _ down: Bool, _ flags: CGEventFlags) {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(12_000)
        }
        key(kVK_Command, true, .maskCommand)
        key(kVK_ANSI_V, true, .maskCommand)
        key(kVK_ANSI_V, false, .maskCommand)
        key(kVK_Command, false, [])

        return true
    }
}
