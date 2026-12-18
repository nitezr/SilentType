import Combine
import SilentKit
import SwiftUI

/// First-run setup in four steps: what SilentType is, permissions, a camera check with the
/// voice model downloading alongside, and a place to try it.
struct WelcomeView: View {
    @ObservedObject var engine: DictationEngine
    let done: () -> Void

    @State private var step = 0
    @State private var granted: Set<Permission> = []
    @State private var check = CameraCheck()
    @State private var cameras: [Camera.Device] = []
    @State private var tryText = ""
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let steps = ["Welcome", "Permissions", "Camera & model", "Try it"]

    var body: some View {
        VStack(spacing: 0) {
            StepBar(steps: steps, current: step).padding(.top, 28)
            Group {
                switch step {
                case 0: intro
                case 1: permissions
                case 2: cameraCheck
                default: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 40)
            .padding(.top, 22)
            footer
        }
        .frame(width: 680, height: 580)
        .onAppear { refresh(); cameras = Camera.devices() }
        .onReceive(tick) { _ in refresh() }
        .onChange(of: step) { _, new in new == 2 ? startCheck() : stopCheck() }
        .onDisappear(perform: stopCheck)
    }

    // MARK: Steps

    private var intro: some View {
        VStack(spacing: 18) {
            BrandMark(size: 64)
            Text("SilentType").font(.system(size: 30, weight: .bold))
            Text("Dictation that learns to read your lips.").font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Feature(symbol: "waveform", title: "Starts as voice dictation", text: "Hold a key while you talk, or tap it to start and tap again to stop. Your words appear wherever you're typing.")
                Feature(symbol: "mouth", title: "Learns your lips as you go", text: "Each dictation also teaches it how your lips move. After about \(Learning.typicalClipsNeeded)–200, you can switch the voice off.")
                Feature(symbol: "lock.shield", title: "Private by design", text: "Speech, lips and cleanup run on this Mac. Cloud cleanup is optional and off unless you add your own key.")
            }
            .padding(.top, 8)
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SilentType needs four permissions").font(.title2.bold())
            Text("Each one is used only while you dictate.").foregroundStyle(.secondary)
            ForEach(Permission.allCases) { p in
                Card(padding: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: p.symbol).font(.title3).frame(width: 28).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).font(.headline)
                            Text(p.why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if granted.contains(p) {
                            StatusChip(text: "Allowed", color: Theme.green)
                        } else {
                            Button("Allow") { Task { await p.request(); refresh() } }.buttonStyle(PrimaryButtonStyle())
                        }
                    }
                }
            }
            Text("Allowed but not working? Quit and reopen SilentType once.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var cameraCheck: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.black)
                    if let img = check.preview {
                        Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: 300, height: 225)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(check.allGood ? Theme.green : Color.clear, lineWidth: 3))
                Picker("Camera", selection: Binding(get: { engine.settings.cameraID ?? "" },
                                                    set: { v in engine.update { $0.cameraID = v.isEmpty ? nil : v }; restartCheck() })) {
                    Text("Built-in (automatic)").tag("")
                    ForEach(cameras) { Text($0.name).tag($0.id) }
                }
                .frame(width: 300)
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("Camera check").font(.title2.bold())
                Text(check.hint).font(.headline).foregroundStyle(check.allGood ? Theme.green : .primary)
                Meter(label: "Distance", value: 1 - min(1, abs(check.faceSize - 1)), ok: (0.6...1.4).contains(check.faceSize))
                Meter(label: "Light", value: check.light, ok: check.light >= 0.5)
                Meter(label: "Centred", value: check.centred, ok: check.centred >= 0.6)
                Divider().padding(.vertical, 4)
                Text("Voice model").font(.headline)
                HStack(spacing: 8) {
                    if engine.speechReady {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text("\(engine.currentVoiceModel?.name ?? "Parakeet") · \(engine.speechReady ? "Ready" : engine.speechStatusText)")
                        .font(.callout)
                }
                Text("One-time download, about \(engine.currentVoiceModel?.downloadMB ?? 480) MB. Runs offline afterwards.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Try it now").font(.title2.bold())
            Text("Click in the box, then hold **\(engine.settings.dictationKeyLabel)** while you say a sentence, or tap it, talk, and tap again.")
            TextEditor(text: $tryText)
                .font(.system(size: 15))
                .frame(height: 120)
                .padding(8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Cheat sheet").font(.headline)
                    Cheat(keys: engine.settings.dictationKeyLabel, text: "Hold while you talk")
                    Cheat(keys: "Tap · Tap", text: "Hands-free: tap to start, tap to stop")
                    Cheat(keys: "Esc", text: "Cancel")
                    Cheat(keys: "⌥⇧V", text: "Paste the last dictation again")
                    Cheat(keys: "Menu bar", text: "Lip learning progress, models and settings")
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if step > 0 { Button("Back") { step -= 1 }.buttonStyle(QuietButtonStyle()) }
            Spacer()
            if step == 1 && granted.count < Permission.allCases.count {
                Text("\(granted.count) of \(Permission.allCases.count) allowed").font(.caption).foregroundStyle(.secondary)
            }
            Button(step == steps.count - 1 ? "Start using SilentType" : "Continue") {
                if step == steps.count - 1 {
                    engine.update { $0.finishedWelcome = true }
                    engine.activate()
                    done()
                } else {
                    step += 1
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 20)
    }

    // MARK: Helpers

    private func refresh() {
        granted = Set(Permission.allCases.filter(\.isGranted))
        if granted.contains(.inputMonitoring) && !engine.hotkeyRunning { engine.activate() }
    }

    private func startCheck() {
        guard Permission.camera.isGranted else { return }
        engine.camera.onCheck = { c in Task { @MainActor in check = c } }
        engine.camera.checking = true
        try? engine.camera.start(deviceID: engine.settings.cameraID)
    }

    private func stopCheck() {
        engine.camera.checking = false
        engine.camera.onCheck = nil
        engine.camera.stop()
    }

    private func restartCheck() {
        stopCheck()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { startCheck() }
    }
}

private struct StepBar: View {
    let steps: [String]
    let current: Int
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 6) {
                    ZStack {
                        Circle().fill(i <= current ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.1)))
                        Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(i <= current ? .white : .secondary)
                    }
                    .frame(width: 22, height: 22)
                    Text(name).font(.system(size: 12, weight: i == current ? .semibold : .regular))
                        .foregroundStyle(i == current ? .primary : .secondary)
                }
                if i < steps.count - 1 { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 24, height: 1) }
            }
        }
    }
}

private struct Feature: View {
    let symbol: String, title: String, text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).frame(width: 28).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 480, alignment: .leading)
    }
}

private struct Meter: View {
    let label: String, value: Double, ok: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.callout)
                Spacer()
                Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? Theme.green : .secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(ok ? AnyShapeStyle(Theme.green) : AnyShapeStyle(Theme.amber))
                        .frame(width: g.size.width * max(0.02, min(1, value)))
                }
            }
            .frame(height: 6)
        }
        .frame(width: 260)
    }
}

private struct Cheat: View {
    let keys: String, text: String
    var body: some View {
        HStack {
            Text(keys).font(.system(size: 12, weight: .semibold, design: .monospaced)).lineLimit(1).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                .frame(width: 110, alignment: .leading)
            Text(text).font(.callout)
        }
    }
}
