import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text at the cursor of the frontmost app by pasting it. The text stays on the clipboard.
enum Typer {
    enum Outcome {
        /// ⌘V was pressed for you.
        case pasted
        /// Accessibility is off: the text is only on the clipboard.
        case needsAccessibility
        /// macOS 27.3+ keeps "post key presses" as its own grant (System & App Protection
        /// Override). Without it a ⌘V is silently dropped, so SilentType doesn't fake one.
        case blockedByMacOS
    }

    /// Whether macOS lets SilentType press keys. macOS answers with the value from launch,
    /// so a grant made while SilentType runs shows only after a restart.
    static var canPostKeys: Bool { CGPreflightPostEventAccess() }

    private static var askedForPosting = false

    static func type(_ text: String) -> Outcome {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        // The text stays on the clipboard, so ⌘V always works by hand.

        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard canPostKeys else {
            if !askedForPosting {
                askedForPosting = true
                _ = CGRequestPostEventAccess()   // shows macOS's own request once
            }
            return .blockedByMacOS
        }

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
        return .pasted
    }

    static let blockedMessage = "Copied. Press ⌘V. To paste by itself, turn SilentType on in System & App Protection Override, then restart SilentType."
    static let accessibilityMessage = "Copied. Press ⌘V. Allow Accessibility for SilentType to paste by itself."
}
