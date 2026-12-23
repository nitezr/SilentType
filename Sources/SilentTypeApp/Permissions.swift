import AppKit
import AVFoundation
import ApplicationServices

/// The macOS permissions SilentType needs, and how to ask for each.
enum Permission: String, CaseIterable, Identifiable {
    case microphone, inputMonitoring, accessibility, camera, paste

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .camera: return "Camera"
        case .inputMonitoring: return "Input Monitoring"
        case .accessibility: return "Accessibility"
        case .paste: return "Paste into apps"
        }
    }

    var symbol: String {
        switch self {
        case .microphone: return "mic.fill"
        case .camera: return "camera.fill"
        case .inputMonitoring: return "keyboard.fill"
        case .accessibility: return "text.cursor"
        case .paste: return "doc.on.clipboard"
        }
    }

    var why: String {
        switch self {
        case .microphone: return "To hear you while you dictate. Audio is turned into text on this Mac and never saved or sent."
        case .camera: return "Optional. For lip reading, an experiment in Labs. While you dictate, SilentType keeps small grey mouth pictures on this Mac to learn from. The camera light shows when it's on."
        case .inputMonitoring: return "To notice when you hold the dictation key. SilentType ignores every other key."
        case .accessibility: return "To read the text around your cursor and the app you're in."
        case .paste: return "To press ⌘V for you. Turn SilentType on in System & App Protection Override, then restart SilentType."
        }
    }

    var isGranted: Bool {
        switch self {
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .inputMonitoring: return CGPreflightListenEventAccess()
        case .accessibility: return AXIsProcessTrusted()
        case .paste: return Typer.canPostKeys
        }
    }

    /// Everything voice dictation uses. The camera is only for the lip reading experiment,
    /// which asks for it when you use it.
    static var allGranted: Bool { allCases.filter { $0 != .camera }.allSatisfy(\.isGranted) }

    /// Shows the system prompt the first time; afterwards opens the right pane of System Settings.
    @MainActor
    func request() async {
        switch self {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                openSettings("Privacy_Microphone")
            }
        case .camera:
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            } else {
                openSettings("Privacy_Camera")
            }
        case .inputMonitoring:
            if !CGRequestListenEventAccess() { openSettings("Privacy_ListenEvent") }
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(options) { openSettings("Privacy_Accessibility") }
        case .paste:
            if !CGRequestPostEventAccess() { openSettings("Privacy_Accessibility") }
        }
    }

    /// Quits and reopens SilentType. macOS only re-reads some grants (like posting key
    /// presses) when an app starts.
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait until this copy is gone: opening it while it's still quitting would do nothing.
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                          path, String(ProcessInfo.processInfo.processIdentifier)]
        try? task.run()
        NSApp.terminate(nil)
    }

    private func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
