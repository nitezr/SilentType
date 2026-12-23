import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text at the cursor of the frontmost app by pasting it. After a paste, whatever you had
/// copied before is put back, unless "Also keep dictation on clipboard" is on. When the paste
/// can't happen, the dictation stays on the clipboard so ⌘V works by hand.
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

    /// Everything on the clipboard, every type of every item, so it can be put back as it was.
    private static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    static func type(_ text: String, keepOnClipboard: Bool = false) -> Outcome {
        let board = NSPasteboard.general
        let saved = keepOnClipboard ? [] : snapshot(board)
        board.clearContents()
        board.setString(text, forType: .string)
        let ours = board.changeCount
        // If the paste can't happen, the text stays on the clipboard, so ⌘V works by hand.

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

        // Put back what you had copied once the app has read the paste. Skip it if anything
        // else touched the clipboard meanwhile, so we never overwrite a newer copy.
        if !keepOnClipboard {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard board.changeCount == ours else { return }
                board.clearContents()
                if !saved.isEmpty { board.writeObjects(saved) }
            }
        }
        return .pasted
    }

    static let blockedMessage = "Copied. Press ⌘V. To paste by itself, turn SilentType on in System & App Protection Override, then restart SilentType."
    static let accessibilityMessage = "Copied. Press ⌘V. Allow Accessibility for SilentType to paste by itself."
}
