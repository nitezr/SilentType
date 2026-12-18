import AppKit
import SilentKit
import SwiftUI

/// First-run setup. The app arrives with no models: you can dictate within a minute using
/// Apple's built-in speech, and every download is something you choose, with its size shown.
struct WelcomeView: View {
    @ObservedObject var engine: DictationEngine
    let done: () -> Void

    enum Step: Int, CaseIterable {
        case hello, permissions, tryIt, voice, lips, ready
        var label: String {
            switch self {
            case .hello: return "Hello"
            case .permissions: return "Permissions"
            case .tryIt: return "Try it"
            case .voice: return "Voice"
            case .lips: return "Lips"
            case .ready: return "Ready"
            }
        }
    }

    /// Kept between launches, because granting "Paste into apps" needs a restart.
    @AppStorage("welcomeStep") private var stored = 0
    @State private var granted: Set<Permission> = []
    @State private var skipped: Set<Permission> = []
    @State private var heardSomething = false
    @State private var firstLast: Date?
    @StateObject private var downloads = VoiceDownloads()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var step: Step { Step(rawValue: stored) ?? .hello }

    var body: some View {
        VStack(spacing: 0) {
            if step != .hello { StepDots(current: step).padding(.top, 22).padding(.bottom, 6) }
            Group {
                switch step {
                case .hello: HelloStep(next: { go(.permissions) })
                case .permissions: PermissionsStep(engine: engine, granted: granted, skipped: $skipped)
                case .tryIt: TryItStep(engine: engine, heard: heardSomething)
                case .voice: VoiceStep(engine: engine, downloads: downloads)
                case .lips: LipsStep(engine: engine)
                case .ready: ReadyStep(engine: engine)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(step)
            if step != .hello { footer }
        }
        .frame(width: 760, height: 600)
        .background(step == .hello ? AnyShapeStyle(Theme.backdrop) : AnyShapeStyle(Color(nsColor: .windowBackgroundColor)))
        .onAppear { firstLast = engine.last?.date; refresh() }
        .onReceive(tick) { _ in refresh() }
        .onChange(of: engine.last) { _, new in
            if let d = new?.date, d != firstLast { withAnimation(.spring(duration: 0.4)) { heardSomething = true } }
        }
    }

    private var footer: some View {
        HStack {
            Button("Back") { go(Step(rawValue: stored - 1) ?? .hello) }
                .buttonStyle(QuietButtonStyle())
            Spacer()
            if let hint = blockedHint {
                Text(hint).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            if step == .ready {
                Button("Start using SilentType") { finish() }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button(continueTitle) { go(Step(rawValue: stored + 1) ?? .ready) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(blockedHint != nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 18)
        .overlay(alignment: .top) { Divider() }
    }

    private var continueTitle: String {
        switch step {
        case .tryIt: return heardSomething ? "Continue" : "Skip for now"
        case .voice: return downloads.progress.isEmpty ? "Continue" : "Continue while it downloads"
        default: return "Continue"
        }
    }

    /// Why Continue is off, if it is.
    private var blockedHint: String? {
        guard step == .permissions else { return nil }
        let required: [Permission] = [.microphone, .inputMonitoring]
        return required.allSatisfy(granted.contains) ? nil : "Microphone and Input Monitoring are needed to dictate"
    }

    private func go(_ next: Step) {
        withAnimation(.spring(duration: 0.45)) { stored = next.rawValue }
        if next == .tryIt { firstLast = engine.last?.date; heardSomething = false }
    }

    private func refresh() {
        granted = Set(Permission.allCases.filter(\.isGranted))
        if granted.contains(.inputMonitoring) && !engine.hotkeyRunning { engine.activate() }
        downloads.refresh()
    }

    private func finish() {
        engine.update { $0.finishedWelcome = true }
        engine.activate()
        stored = 0
        done()
    }
}

// MARK: - Step 0: hello

private struct HelloStep: View {
    let next: () -> Void
    @State private var beat = 0
    private let timer = Timer.publish(every: 2.4, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 34)
            AppIconView(size: 96)
                .shadow(color: Theme.violet.opacity(0.55), radius: 28, y: 8)
            Text("Talk now. Go silent later.")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.top, 22)
            Text("SilentType types what you say. Every time you dictate, it also learns how your lips move, so one day it can type words you only mouth.")
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .padding(.top, 10)

            HStack(spacing: 14) {
                StoryCard(index: 1, symbol: "waveform", title: "Talk", text: "Hold a key, speak, and the text lands at your cursor.", lit: beat == 0)
                StoryCard(index: 2, symbol: "mouth", title: "It learns", text: "Your lips and AirPods motion are saved with each dictation, on this Mac.", lit: beat == 1)
                StoryCard(index: 3, symbol: "speaker.slash", title: "Go silent", text: "After about 200 dictations, just mouth the words.", lit: beat == 2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 30)
            .padding(.horizontal, 40)

            HStack(spacing: 8) {
                Image(systemName: "shippingbox").foregroundStyle(Theme.pink)
                Text("The app is 28 MB with no models inside. Nothing downloads unless you click Download.")
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1).fixedSize()
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.white.opacity(0.08), in: Capsule())
            .padding(.top, 26)

            Spacer(minLength: 20)
            Button("Let's set it up") { next() }
                .buttonStyle(PrimaryButtonStyle())
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Spacer(minLength: 34)
        }
        .onReceive(timer) { _ in withAnimation(.easeInOut(duration: 0.5)) { beat = (beat + 1) % 3 } }
    }
}

private struct StoryCard: View {
    let index: Int
    let symbol: String
    let title: String
    let text: String
    let lit: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(lit ? Color.white : Theme.violet)
                    .frame(width: 30, height: 30)
                    .background(lit ? AnyShapeStyle(Theme.accentDiagonal) : AnyShapeStyle(Color.white.opacity(0.08)), in: Circle())
                Text("\(index). \(title)").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            }
            Text(text).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.68)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(.white.opacity(lit ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(lit ? Theme.violet.opacity(0.7) : .white.opacity(0.08)))
        .scaleEffect(lit ? 1.03 : 1)
    }
}

// MARK: - Step 1: permissions, one at a time

private struct PermissionsStep: View {
    @ObservedObject var engine: DictationEngine
    let granted: Set<Permission>
    @Binding var skipped: Set<Permission>

    private var current: Permission? {
        Permission.allCases.first { !granted.contains($0) && !skipped.contains($0) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            VStack(alignment: .leading, spacing: 4) {
                StepTitle(title: "Give SilentType what it needs", subtitle: "One at a time. Everything stays on this Mac.")
                    .padding(.bottom, 12)
                ForEach(Permission.allCases) { p in
                    HStack(spacing: 10) {
                        Image(systemName: granted.contains(p) ? "checkmark.circle.fill" : (p == current ? "circle.dotted" : "circle"))
                            .font(.system(size: 16))
                            .foregroundStyle(granted.contains(p) ? Theme.green : (p == current ? Theme.violet : Color.secondary.opacity(0.5)))
                        Text(p.title).font(.system(size: 13, weight: p == current ? .semibold : .regular)).lineLimit(1)
                        Spacer(minLength: 4)
                        if skipped.contains(p) && !granted.contains(p) {
                            Button("Allow") { skipped.remove(p) }.buttonStyle(.link).font(.caption)
                        }
                    }
                    .padding(.vertical, 7).padding(.horizontal, 10)
                    .background(p == current ? Theme.violet.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .frame(width: 280)

            Group {
                if let p = current {
                    PermissionCard(permission: p, onSkip: optional(p) ? { withAnimation { _ = skipped.insert(p) } } : nil)
                        .id(p)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                } else {
                    AllSetCard()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 32).padding(.top, 20)
        .animation(.spring(duration: 0.4), value: current)
    }

    private func optional(_ p: Permission) -> Bool { p == .camera || p == .accessibility || p == .paste }
}

private struct PermissionCard: View {
    let permission: Permission
    let onSkip: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: permission.symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Theme.accentDiagonal, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(permission.title).font(.system(size: 22, weight: .bold))
            Text(permission.why).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.amber)
                Text(withoutIt).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if permission == .paste {
                VStack(alignment: .leading, spacing: 6) {
                    Text("In System Settings:").font(.system(size: 12.5, weight: .semibold))
                    Text("1. Find SilentType under System & App Protection Override.")
                    Text("2. Choose \"All apps\". Picking only some apps still blocks pasting.")
                    Text("3. Come back and click Restart SilentType.")
                }
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button(permission == .paste ? "Open System Settings" : "Allow \(permission.title)") {
                    Task { await permission.request() }
                }
                .buttonStyle(PrimaryButtonStyle())
                if permission == .paste {
                    Button("Restart SilentType") { Permission.relaunch() }.buttonStyle(QuietButtonStyle())
                }
                Spacer()
                if let onSkip { Button("Not now", action: onSkip).buttonStyle(.link) }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: 400, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    private var withoutIt: String {
        switch permission {
        case .microphone: return "Without it: SilentType can't hear you, so voice dictation won't work."
        case .camera: return "Without it: dictation still works, but SilentType can't learn your lips or go silent."
        case .inputMonitoring: return "Without it: holding the dictation key does nothing."
        case .accessibility: return "Without it: cleanup can't see the app you're in, so text fits the context less well."
        case .paste: return "Without it: text is copied and you press ⌘V yourself."
        }
    }
}

private struct AllSetCard: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(Theme.green)
            Text("All set").font(.system(size: 22, weight: .bold))
            Text("Next, try a dictation. No download needed.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: 400)
    }
}

// MARK: - Step 2: try it with Apple speech

private struct TryItStep: View {
    @ObservedObject var engine: DictationEngine
    let heard: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepTitle(title: "Try it now",
                      subtitle: "This uses Apple's speech recognition, which is built into macOS. Nothing to download.")
            HStack(spacing: 12) {
                KeyCap(text: engine.settings.dictationKeyLabel)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hold it, say a sentence, let go.").font(.system(size: 14, weight: .semibold))
                    Text("Or tap it once to start and tap again to finish.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                LevelBars(level: engine.phase == .listening ? engine.level : 0)
            }
            .padding(16)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(10)
                if text.isEmpty {
                    Text("Click here, then try: \"SilentType is typing this for me.\"")
                        .font(.system(size: 15)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 15).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 150)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? Theme.violet.opacity(0.6) : Color.primary.opacity(0.1)))

            if heard, let last = engine.last {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("It worked.").font(.system(size: 13.5, weight: .semibold))
                        Text("Heard by \(last.engine). Your lips were saved with it for learning.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Text(statusLine).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40).padding(.top, 14)
        .onAppear { focused = true }
    }

    private var statusLine: String {
        switch engine.phase {
        case .listening: return "Listening…"
        case .transcribing: return "Turning speech into text…"
        case .polishing: return "Tidying up…"
        case .problem(let why): return why
        default: return engine.speechReady ? "Ready when you are." : engine.speechStatusText
        }
    }
}

// MARK: - Step 3: choose a voice model

private struct VoiceStep: View {
    @ObservedObject var engine: DictationEngine
    @ObservedObject var downloads: VoiceDownloads
    @State private var tip = 0
    private let timer = Timer.publish(every: 4, on: .main, in: .common).autoconnect()
    private let tips = [
        "Tip: tap the key once for hands-free dictation, and press Esc to cancel.",
        "Tip: add names and jargon under Vocabulary so they're spelled right.",
        "Tip: per-app modes can make Slack casual and Mail formal.",
        "Tip: you can keep using SilentType while this downloads.",
    ]

    /// Apple speech first: it works right now. Then the downloads, best first.
    private var models: [ModelInfo] {
        let all = ModelCatalog.voice.filter { $0.available && ($0.id != NemotronModel.id || NemotronModel.isOnThisMac) }
        return all.filter { $0.id == "apple-speech" } + all.filter { $0.id != "apple-speech" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StepTitle(title: "Pick your voice model",
                      subtitle: "Apple speech works now. Download a bigger model for better accuracy. You can change this any time in Models.")
            VStack(spacing: 8) {
                ForEach(models) { m in row(m) }
            }
            if !downloads.progress.isEmpty {
                Text(tips[tip % tips.count])
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .id(tip).transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40).padding(.top, 14)
        .onReceive(timer) { _ in withAnimation { tip += 1 } }
        .onChange(of: downloads.installed) { old, new in
            // A model that just finished downloading becomes the one in use.
            if let fresh = new.subtracting(old).first(where: { $0 != "apple-speech" }) {
                engine.update { $0.voiceModel = fresh }
            }
        }
    }

    private func row(_ m: ModelInfo) -> some View {
        let selected = engine.settings.voiceModel == m.id
        let installed = downloads.installed.contains(m.id)
        return HStack(spacing: 14) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 18)).foregroundStyle(selected ? Theme.violet : Color.secondary.opacity(0.6))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    ForEach(m.badges.prefix(1), id: \.self) { b in
                        Text(b).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.violet)
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.violet.opacity(0.12)))
                    }
                }
                Text(m.bestFor).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 4) {
                Score(label: "Accuracy", value: m.accuracy)
                Score(label: "Speed", value: m.speed)
            }
            .frame(width: 150, alignment: .leading)
            Group {
                if let p = downloads.progress[m.id] {
                    VStack(alignment: .trailing, spacing: 4) {
                        ProgressView(value: p).frame(width: 110)
                        Text("\(Int(p * Double(m.downloadMB))) of \(m.downloadMB) MB")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                } else if m.id == "apple-speech" {
                    sizeTag("Built in")
                } else if installed {
                    if selected { sizeTag("In use") } else {
                        Button("Use") { engine.update { $0.voiceModel = m.id } }.buttonStyle(QuietButtonStyle())
                    }
                } else {
                    Button("Download \(m.downloadMB) MB") { downloads.download(m.id) }.buttonStyle(QuietButtonStyle())
                }
            }
            .frame(width: 130, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(selected ? Theme.violet.opacity(0.08) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.violet.opacity(0.4) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { if installed { engine.update { $0.voiceModel = m.id } } }
    }

    private func sizeTag(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }
}

// MARK: - Step 4: lips and motion

private struct LipsStep: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepTitle(title: "Teach it your lips",
                      subtitle: "While you dictate by voice, SilentType quietly collects what it needs to learn silent dictation.")
            HStack(alignment: .top, spacing: 14) {
                LearnCard(symbol: "mouth", title: "Lips", text: "Small grey pictures of your mouth, saved with each dictation. The camera light shows while you dictate.",
                          isOn: Binding(get: { engine.settings.learnLips }, set: { v in engine.update { $0.learnLips = v } }))
                LearnCard(symbol: "airpodspro", title: "AirPods motion", text: "If you wear AirPods Pro, their motion sensors pick up jaw movement. About 1 KB a second.",
                          isOn: Binding(get: { engine.settings.airpodsMotion }, set: { v in engine.update { $0.airpodsMotion = v } }))
            }
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 7)
                    Circle().trim(from: 0, to: min(1, Double(engine.clipCount) / 200))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(engine.clipCount)").font(.system(size: 15, weight: .bold).monospacedDigit())
                }
                .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(engine.clipCount) of about 200 dictations").font(.system(size: 14, weight: .semibold))
                    Text("SilentType tests how well it reads you every 25 dictations after that. You decide when to go silent.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 12) {
                Image(systemName: "shippingbox").foregroundStyle(Theme.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lip reading model, \(LipModelPackage.sizeMB) MB").font(.system(size: 13.5, weight: .semibold))
                    Text("Only needed when you're ready to go silent. You can get it later from Models.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let p = engine.lipDownload {
                    VStack(alignment: .trailing, spacing: 4) {
                        ProgressView(value: p).frame(width: 110)
                        Text("\(Int(p * Double(LipModelPackage.sizeMB))) of \(LipModelPackage.sizeMB) MB")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                } else if engine.lipModelReady {
                    Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green).font(.system(size: 12.5, weight: .medium))
                } else {
                    Button("Download now") { engine.downloadLipModel() }.buttonStyle(QuietButtonStyle())
                }
            }
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
            if let e = engine.lipDownloadError { Text(e).font(.caption).foregroundStyle(.red) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40).padding(.top, 14)
    }
}

private struct LearnCard: View {
    let symbol: String
    let title: String
    let text: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.violet)
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Step 5: ready

private struct ReadyStep: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        VStack(spacing: 18) {
            AppIconView(size: 72).padding(.top, 10)
            Text("You're ready").font(.system(size: 26, weight: .bold, design: .rounded))
            Text("SilentType lives in your menu bar. Here's everything you need.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                cheat(engine.settings.dictationKeyLabel, "Hold to dictate, let go to finish")
                Divider()
                cheat("Tap", "Tap the key once for hands-free, tap again to finish")
                Divider()
                cheat("esc", "Cancel a dictation")
                Divider()
                cheat("Models", "Download better voice, lip or cleanup models any time")
            }
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(maxWidth: 520)
            HStack {
                Text("Open SilentType when you log in").font(.system(size: 13))
                Spacer()
                Toggle("", isOn: Binding(get: { engine.settings.launchAtLogin }, set: { v in engine.update { $0.launchAtLogin = v } }))
                    .labelsHidden().toggleStyle(.switch)
            }
            .frame(maxWidth: 520)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40).padding(.top, 8)
    }

    private func cheat(_ key: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            KeyCap(text: key).frame(width: 120, alignment: .leading)
            Text(text).font(.system(size: 13)).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: - Shared pieces

private struct StepTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .bold))
            Text(subtitle).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StepDots: View {
    let current: WelcomeView.Step
    var body: some View {
        HStack(spacing: 6) {
            ForEach(WelcomeView.Step.allCases.dropFirst(), id: \.self) { s in
                HStack(spacing: 6) {
                    Circle()
                        .fill(s.rawValue <= current.rawValue ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.15)))
                        .frame(width: 8, height: 8)
                    Text(s.label).font(.system(size: 11.5, weight: s == current ? .semibold : .regular))
                        .foregroundStyle(s == current ? Color.primary : Color.secondary).lineLimit(1).fixedSize()
                }
                if s != .ready {
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 22, height: 1)
                }
            }
        }
    }
}

private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
    }
}

private struct LevelBars: View {
    let level: Float
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<7, id: \.self) { i in
                let shape = [0.45, 0.7, 0.9, 1.0, 0.9, 0.7, 0.45][i]
                Capsule()
                    .fill(level > 0.01 ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.15)))
                    .frame(width: 4, height: 6 + 22 * CGFloat(min(1, Double(level) * 3)) * shape)
            }
        }
        .frame(height: 30)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

private struct Score: View {
    let label: String
    let value: Int
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 56, alignment: .leading).lineLimit(1)
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(i < value ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.1)))
                        .frame(width: 12, height: 5)
                }
            }
        }
    }
}

/// The app's own icon, used wherever the brand appears.
struct AppIconView: View {
    var size: CGFloat = 48
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
