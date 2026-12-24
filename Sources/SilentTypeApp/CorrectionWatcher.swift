import AppKit
import ApplicationServices
import SilentKit
import SwiftUI

/// After a dictation is pasted, watches that text field for a little while. If you respell a
/// word SilentType typed (pria → Priya), it offers to remember the right spelling. It reads only
/// the field it just typed into, and only counts changes made while you were using the keyboard,
/// because apps also change their own fields. It never reads password fields or private apps, and
/// keeps nothing.
@MainActor
final class CorrectionWatcher {
    private var timer: Timer?
    private var field: AXUIElement?
    private var pasted = ""
    private var baseline = ""
    private var baselineTime = Date()
    private var lastSeen = ""
    private var stableTicks = 0
    private var ticks = 0
    private let prompt = CorrectionPrompt()

    /// Seconds between looks, how long to watch, and how long the text must stay unchanged first.
    private let interval = 1.0, watchFor = 40, settleTicks = 2

    var onLearn: ((Corrections.Found) -> Void)?

    func watch(pasted text: String, settings: SilentKit.Settings) {
        stop()
        guard settings.learnCorrections, AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication,
              !settings.privateApps.contains(app.bundleIdentifier ?? "") else { return }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        pasted = text
        // Give the paste a moment to land before taking the "before" picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let field: AXUIElement = Self.attribute(appElement, kAXFocusedUIElementAttribute) else { return }
            let role: String? = Self.attribute(field, kAXRoleAttribute)
            let subrole: String? = Self.attribute(field, kAXSubroleAttribute)
            guard role != "AXSecureTextField", subrole != (kAXSecureTextFieldSubrole as String),
                  let value: String = Self.attribute(field, kAXValueAttribute), value.contains(text) else { return }
            AXUIElementSetMessagingTimeout(field, 0.15)
            self.field = field
            self.baseline = value
            self.baselineTime = Date()
            self.lastSeen = value
            self.ticks = 0
            self.stableTicks = 0
            self.timer = Timer.scheduledTimer(withTimeInterval: self.interval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick(ask: settings.askBeforeLearning) }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        field = nil
    }

    private func tick(ask: Bool) {
        ticks += 1
        guard let field, ticks <= watchFor, let now: String = Self.attribute(field, kAXValueAttribute) else { stop(); return }
        if now != lastSeen {
            lastSeen = now
            stableTicks = 0
            if !typedSinceBaseline {
                // The app changed its own field (formatting, a placeholder). Compare from here on.
                guard let part = Corrections.pastedPart(pasted: pasted, fieldAfterPaste: baseline, fieldNow: now),
                      !part.isEmpty else { stop(); return }
                pasted = part
                baseline = now
                baselineTime = Date()
            }
            return
        }
        stableTicks += 1
        guard stableTicks >= settleTicks, now != baseline else { return }
        guard let found = Corrections.find(pasted: pasted, fieldAfterPaste: baseline, fieldNow: now) else {
            // A change that isn't a fix (more typing, a rewrite): keep watching from here.
            if !now.contains(pasted) { stop() }
            return
        }
        stop()
        if ask {
            prompt.show(found) { [weak self] in self?.onLearn?(found) }
        } else {
            onLearn?(found)
            prompt.showLearned(found)
        }
    }

    /// Whether a key was pressed after the "before" picture. SilentType's own ⌘V comes earlier.
    private var typedSinceBaseline: Bool {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < Date().timeIntervalSince(baselineTime)
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        if T.self == AXUIElement.self, CFGetTypeID(value) == AXUIElementGetTypeID() { return (value as! T) }
        return value as? T
    }
}

/// A small card above the pill: "Remember 'Priya'?" with Add and Not now. Doesn't take focus.
@MainActor
final class CorrectionPrompt {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ found: Corrections.Found, add: @escaping () -> Void) {
        present(CorrectionCard(found: found, learned: false, add: { [weak self] in add(); self?.hide() },
                               dismiss: { [weak self] in self?.hide() }), seconds: 15)
    }

    func showLearned(_ found: Corrections.Found) {
        present(CorrectionCard(found: found, learned: true, add: {}, dismiss: { [weak self] in self?.hide() }), seconds: 4)
    }

    private func present(_ card: CorrectionCard, seconds: Double) {
        hide()
        let host = NSHostingView(rootView: card)
        host.frame.size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = host
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: visible.midX - p.frame.width / 2, y: visible.minY + 76))
        }
        p.orderFrontRegardless()
        panel = p
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }
}

struct CorrectionCard: View {
    let found: Corrections.Found
    let learned: Bool
    let add: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: learned ? "checkmark.circle.fill" : "text.badge.plus")
                .font(.system(size: 16)).foregroundStyle(learned ? Theme.green : Theme.pink)
            VStack(alignment: .leading, spacing: 2) {
                Text(learned ? "Added “\(found.to)” to Vocabulary" : "Remember “\(found.to)”?")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text("You changed “\(found.from)” to “\(found.to)”.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.7))
            }
            if !learned {
                Button("Not now", action: dismiss).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 8)
                Button(action: add) {
                    Text("Add to Vocabulary").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.86)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .padding(10)
        .fixedSize()
    }
}
