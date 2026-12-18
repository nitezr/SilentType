import AppKit
import SilentKit
import SwiftUI

/// A keycap-style field: click Record, press a key combination, done. Esc cancels.
struct ShortcutRecorder: View {
    @ObservedObject var engine: DictationEngine
    /// What this shortcut is called, used in conflict messages ("paste last").
    let name: String
    let value: KeyCombo?
    /// Other SilentType shortcuts, by name, to check for clashes.
    let others: [String: KeyCombo?]
    let set: (KeyCombo?) -> Void

    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Button(action: toggle) {
                    Text(recording ? "Press keys…" : (value?.label ?? "Not set"))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(recording ? Theme.violet : (value == nil ? .secondary : .primary))
                        .frame(minWidth: 96)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(recording ? 0.10 : 0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(recording ? Theme.violet : Color.primary.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(recording ? "Press a key with ⌘, ⌥ or ⌃. Esc cancels." : "Click, then press the new shortcut")
                if value != nil && !recording {
                    Button { set(nil); message = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Turn off this shortcut")
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
            } else if recording {
                Text("Esc to cancel").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        message = nil
        recording = true
        engine.shortcutsPaused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        engine.shortcutsPaused = false
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == 53 { stop(); return }   // Esc
        var mods: UInt = 0
        let f = event.modifierFlags
        if f.contains(.command) { mods |= KeyCombo.command }
        if f.contains(.option) { mods |= KeyCombo.option }
        if f.contains(.control) { mods |= KeyCombo.control }
        if f.contains(.shift) { mods |= KeyCombo.shift }
        let isFunctionKey = (96...122).contains(Int(event.keyCode)) && f.contains(.function)
        guard mods & (KeyCombo.command | KeyCombo.option | KeyCombo.control) != 0 || isFunctionKey else {
            message = "Add ⌘, ⌥ or ⌃ so it doesn't type a letter."
            return
        }
        let combo = KeyCombo(keyCode: Int(event.keyCode), modifiers: mods, key: Self.keyName(event))
        if let who = KeyCombo.conflict(combo, others: others) {
            message = "\(combo.label) is already used by \(who)."
            return
        }
        set(combo)
        message = nil
        stop()
    }

    static func keyName(_ e: NSEvent) -> String {
        switch e.keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: break
        }
        let fkeys: [UInt16: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                                       100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let f = fkeys[e.keyCode] { return f }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }
}

/// A fixed key shown as a keycap (for keys that can't be changed, like Esc).
struct Keycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }
}
