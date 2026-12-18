import AppKit
import AVFoundation
import ApplicationServices

/// The macOS permissions SilentType needs, and how to ask for each.
enum Permission: String, CaseIterable, Identifiable {
    case microphone, camera, inputMonitoring, accessibility

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .camera: return "Camera"
        case .inputMonitoring: return "Input Monitoring"
        case .accessibility: return "Accessibility"
        }
    }

    var symbol: String {
        switch self {
        case .microphone: return "mic.fill"
        case .camera: return "camera.fill"
        case .inputMonitoring: return "keyboard.fill"
        case .accessibility: return "text.cursor"
        }
    }

    var why: String {
        switch self {
        case .microphone: return "To hear you while you dictate. Audio is turned into text on this Mac and never saved or sent."
        case .camera: return "To learn and read your lips. Only small grey mouth pictures are kept, on this Mac."
        case .inputMonitoring: return "To notice when you hold the dictation key. SilentType ignores every other key."
        case .accessibility: return "To type the finished text into the app you're using."
        }
    }

    var isGranted: Bool {
        switch self {
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .inputMonitoring: return CGPreflightListenEventAccess()
        case .accessibility: return AXIsProcessTrusted()
        }
    }

    static var allGranted: Bool { allCases.allSatisfy(\.isGranted) }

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
        }
    }

    private func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
