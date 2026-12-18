import AppKit
import ApplicationServices
import SilentKit

/// Reads what you're looking at, through Accessibility, at the moment you start dictating:
/// the app, the window title, the text before your cursor and any selected text.
/// It's used only to make the cleanup fit, is never stored, and never leaves this Mac.
enum ScreenContext {
    static func capture(settings: SilentKit.Settings) -> ScreenSnapshot {
        let app = NSWorkspace.shared.frontmostApplication
        var snap = ScreenSnapshot(appName: app?.localizedName, bundleID: app?.bundleIdentifier)
        guard settings.screenContext, let app, AXIsProcessTrusted(),
              !settings.privateApps.contains(app.bundleIdentifier ?? "") else { return snap }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        if let window: AXUIElement = attribute(appElement, kAXFocusedWindowAttribute) {
            snap.windowTitle = attribute(window, kAXTitleAttribute)
        }
        guard let field: AXUIElement = attribute(appElement, kAXFocusedUIElementAttribute) else { return snap }
        // Never read password fields.
        let role: String? = attribute(field, kAXRoleAttribute)
        let subrole: String? = attribute(field, kAXSubroleAttribute)
        if subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField" { return ScreenSnapshot(appName: snap.appName, bundleID: snap.bundleID) }

        snap.selectedText = attribute(field, kAXSelectedTextAttribute)
        if let value: String = attribute(field, kAXValueAttribute) {
            var cursor = value.count
            if let rangeValue: AXValue = attribute(field, kAXSelectedTextRangeAttribute) {
                var range = CFRange()
                if AXValueGetValue(rangeValue, .cfRange, &range) { cursor = min(max(0, range.location), value.utf16.count) }
            }
            let utf16 = Array(value.utf16)
            let start = max(0, cursor - 600)
            snap.textBefore = String(utf16CodeUnits: Array(utf16[start..<min(cursor, utf16.count)]), count: min(cursor, utf16.count) - start)
        }
        return snap
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        if T.self == AXUIElement.self, CFGetTypeID(value) == AXUIElementGetTypeID() { return (value as! T) }
        if T.self == AXValue.self, CFGetTypeID(value) == AXValueGetTypeID() { return (value as! T) }
        return value as? T
    }
}
