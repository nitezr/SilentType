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
    /// Also accept one key on its own (Right ⌘, Fn), to hold like the dictation key.
    var single = false
    let set: (KeyCombo?) -> Void

    @State private var recording = false
    /// A modifier key that is down with nothing else: letting go of it picks that key.
    @State private var lone: Int?
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Button(action: toggle) {
                    Text(recording ? "Press keys…" : (value?.label ?? (single ? "Set key" : "Not set")))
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
                .help(recording ? (single ? "Press one key like Right ⌘, or a combination like ⌥1. Esc cancels." : "Press a key with ⌘, ⌥ or ⌃. Esc cancels.")
                      : "Click, then press the new shortcut")
                if (value != nil && !recording) || single {
                    Button { set(nil); message = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Turn off this shortcut")
                        // In a list, keep the space so every row's key lines up.
                        .opacity(value == nil || recording ? 0 : 1).disabled(value == nil || recording)
                        .accessibilityHidden(value == nil || recording)
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing).frame(maxWidth: single ? 170 : 300, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            } else if recording {
                Text(single ? "One key or a combination" : "Esc to cancel").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        message = nil
        recording = true
        engine.shortcutsPaused = true
        lone = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: single ? [.keyDown, .flagsChanged] : .keyDown) { event in
            if event.type == .flagsChanged { modifier(event) } else { lone = nil; handle(event) }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        engine.shortcutsPaused = false
    }

    /// A modifier pressed and let go with no other key in between is a single key.
    private func modifier(_ event: NSEvent) {
        let code = Int(event.keyCode)
        let down = event.modifierFlags.intersection([.command, .option, .shift, .control, .function])
        if down.isEmpty {
            let picked = lone
            lone = nil
            guard let picked, picked == code, let key = KeyCombo.single(picked) else { return }
            if let why = KeyCombo.singleKeyRefusal(picked) { message = why; return }
            accept(key)
        } else {
            // A second modifier means a combination is on its way.
            lone = lone == nil && [NSEvent.ModifierFlags.command, .option, .shift, .control, .function].contains(down) ? code : nil
        }
    }

    private func accept(_ combo: KeyCombo) {
        if combo.isSingleKey, combo.keyCode == engine.settings.dictationKeyCode {
            message = "\(combo.label) is already your dictation key."
            return
        }
        if let who = KeyCombo.conflict(combo, others: others) {
            message = "\(combo.label) is already used by \(who)."
            return
        }
        set(combo)
        message = nil
        stop()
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
            message = single ? "That key types a letter. Add ⌘, ⌥ or ⌃, or use a key like Right ⌘." : "Add ⌘, ⌥ or ⌃ so it doesn't type a letter."
            return
        }
        accept(KeyCombo(keyCode: Int(event.keyCode), modifiers: mods, key: Self.keyName(event)))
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

/// Records one key to hold for dictation: any modifier key on its own, or an F-key.
/// Refuses keys that would type or that Esc needs, and warns about keys that may clash.
struct HoldKeyRecorder: View {
    @ObservedObject var engine: DictationEngine
    let value: HoldKey?
    let set: (HoldKey) -> Void

    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?
    @State private var refused = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button(action: { recording ? stop() : start() }) {
                Text(recording ? "Press a key…" : (value?.label ?? "Not set"))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(recording ? Theme.violet : (value == nil ? .secondary : .primary))
                    .frame(minWidth: 120)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(recording ? 0.10 : 0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(recording ? Theme.violet : Color.primary.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Click, then press the key you want to hold. Esc cancels.")
            if let message {
                Text(message).font(.caption).foregroundStyle(refused ? .red : .orange)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 300, alignment: .trailing)
            } else if recording {
                Text("Esc to cancel").font(.caption).foregroundStyle(.secondary)
            } else if value == nil {
                Text("Dictation is off until you pick a key.").font(.caption).foregroundStyle(.orange)
            } else if let w = value.flatMap({ HoldKey.warning($0.keyCode) }) {
                Text(w).font(.caption).foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 300, alignment: .trailing)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        message = nil
        recording = true
        engine.shortcutsPaused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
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
        let code = Int(event.keyCode)
        if event.type == .keyDown && code == 53 { stop(); return }
        // A modifier key reports a flags change on press and on release; take the press only.
        if event.type == .flagsChanged {
            guard HoldKey.modifierNames[code] != nil,
                  !event.modifierFlags.intersection([.command, .option, .shift, .control, .function]).isEmpty else { return }
        }
        if let why = HoldKey.refusal(code) {
            message = why
            refused = true
            return
        }
        let key = HoldKey(keyCode: code, label: HoldKey.name(code) ?? "Key \(code)")
        if let who = engine.settings.namedShortcuts.first(where: { $0.value?.isSingleKey == true && $0.value?.keyCode == key.keyCode })?.key {
            message = "\(key.label) is already SilentType's \(who) shortcut."
            refused = true
            return
        }
        refused = false
        message = nil
        set(key)
        stop()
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
