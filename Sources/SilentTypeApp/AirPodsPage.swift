import AppKit
import Combine
import CoreMotion
import SilentKit
import SwiftUI

/// Streams AirPods motion for the live charts on the AirPods page. Runs only while the page can be seen.
@MainActor
final class MotionMonitor: ObservableObject {
    struct Point { let t: Double; let v: (Double, Double, Double) }

    @Published private(set) var acceleration: [Point] = []
    @Published private(set) var rotation: [Point] = []
    @Published private(set) var attitude: [Point] = []
    @Published private(set) var gravity: (Double, Double, Double) = (0, 0, 0)
    @Published private(set) var samples = 0
    @Published private(set) var rate: Double = 0
    @Published private(set) var streaming = false
    @Published private(set) var connected = false

    static let window = 8.0
    private let manager = CMHeadphoneMotionManager()
    private let queue = OperationQueue()
    private var start = Date()
    private var rateWindow: [Double] = []
    private var delegate: Delegate?

    var available: Bool { manager.isDeviceMotionAvailable }
    var authorization: CMAuthorizationStatus { CMHeadphoneMotionManager.authorizationStatus() }

    func begin() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        let d = Delegate { [weak self] on in Task { @MainActor in self?.connected = on; if !on { self?.streaming = false } } }
        delegate = d
        manager.delegate = d
        start = Date()
        acceleration = []; rotation = []; attitude = []; rateWindow = []
        queue.maxConcurrentOperationCount = 1
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let m = motion else { return }
            let now = Date()
            Task { @MainActor in self?.add(m, at: now) }
        }
    }

    func end() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        streaming = false
    }

    private func add(_ m: CMDeviceMotion, at now: Date) {
        // A last reading can arrive just after stopping.
        guard manager.isDeviceMotionActive else { return }
        let t = now.timeIntervalSince(start)
        streaming = true
        connected = true
        samples += 1
        gravity = (m.gravity.x, m.gravity.y, m.gravity.z)
        acceleration.append(Point(t: t, v: (m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z)))
        rotation.append(Point(t: t, v: (m.rotationRate.x, m.rotationRate.y, m.rotationRate.z)))
        attitude.append(Point(t: t, v: (m.attitude.pitch, m.attitude.roll, m.attitude.yaw)))
        let cutoff = t - Self.window
        acceleration.removeAll { $0.t < cutoff }
        rotation.removeAll { $0.t < cutoff }
        attitude.removeAll { $0.t < cutoff }
        rateWindow.append(t)
        rateWindow.removeAll { $0 < t - 1 }
        rate = Double(rateWindow.count)
    }

    private final class Delegate: NSObject, CMHeadphoneMotionManagerDelegate {
        let change: (Bool) -> Void
        init(_ change: @escaping (Bool) -> Void) { self.change = change }
        func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) { change(true) }
        func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) { change(false) }
    }
}

/// Its own tab: what AirPods motion is, the live signal, and the switch to record it with dictations.
struct AirPodsPage: View {
    @ObservedObject var engine: DictationEngine
    @StateObject private var monitor = MotionMonitor()
    @State private var score: MotionScore?
    /// Counted only when a clip is added or removed, because counting reads the whole clips folder.
    @State private var motionCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .top, spacing: Space.l) {
                Text("AirPods Pro have motion sensors, and your jaw moves the earbuds very slightly when you talk. If you turn it on, SilentType saves that motion with each dictation and checks how many words it can read from it. Today motion doesn't read words: dictation and silent mode use your voice and your lips only. Recording it is optional.")
                    .font(Typo.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.m)
                StatusPill(text: statusText, on: monitor.streaming)
            }
            .padding(.top, -(Space.xl - Space.xs))

            MotionProgress(motion: motionCount, clips: engine.clipCount, on: engine.settings.airpodsMotion,
                           score: score, lips: engine.learning.silentAccuracy)

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    OptionRow(title: "Record motion with each dictation", help: "Off by default. About 1 KB a second, saved next to the mouth clip on this Mac. Only while you dictate with AirPods in.") {
                        Toggle("", isOn: Binding(get: { engine.settings.airpodsMotion }, set: { v in
                            engine.update { $0.airpodsMotion = v }
                            if v { monitor.begin() }
                        })).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    HStack(spacing: 28) {
                        Fact(label: "Status", value: statusText)
                        Fact(label: "Sample rate", value: monitor.streaming ? String(format: "%.0f Hz", monitor.rate) : "—")
                        Fact(label: "Samples", value: "\(monitor.samples)")
                        Fact(label: "Gravity (x, y, z)", value: monitor.streaming ? String(format: "%.2f, %.2f, %.2f", monitor.gravity.0, monitor.gravity.1, monitor.gravity.2) : "—")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Live motion (last 8 seconds)", detail: "Put your AirPods in and try talking, then mouthing the same words. Watch how the lines move.")
                Card {
                    VStack(alignment: .leading, spacing: 18) {
                        MotionChart(title: "Acceleration (g)", explain: "Small pushes from your jaw as you speak.",
                                    labels: ["x", "y", "z"], colors: [.red, .green, .blue], points: monitor.acceleration)
                        MotionChart(title: "Rotation rate (rad/s)", explain: "How fast your head turns or tilts.",
                                    labels: ["x", "y", "z"], colors: [.red, .green, .blue], points: monitor.rotation)
                        MotionChart(title: "Head angle (rad)", explain: "Pitch is nodding, roll is tilting, yaw is turning.",
                                    labels: ["pitch", "roll", "yaw"], colors: [.orange, .purple, .cyan], points: monitor.attitude)
                    }
                }
            }

            Text("Motion is read only while you can see this page or while you dictate with the switch on. It never leaves this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { motionCount = ClipStore.motionCount }
        .onChange(of: engine.clipCount) { motionCount = ClipStore.motionCount }
        .task(id: motionCount) {
            score = await Task.detached(priority: .utility) { MotionScore.measure() }.value
        }
        .background(VisibilityWatcher { $0 ? monitor.begin() : monitor.end() })
        .onDisappear { monitor.end() }
    }

    private var statusText: String {
        if !monitor.available { return "No AirPods with motion" }
        switch monitor.authorization {
        case .denied, .restricted: return "Motion permission off"
        default: break
        }
        if monitor.streaming { return "Streaming" }
        return "Waiting for AirPods"
    }
}

/// Says when the window around a view is shown or hidden. Closing a window doesn't call onDisappear,
/// because SilentType keeps the window to open it again.
private struct VisibilityWatcher: NSViewRepresentable {
    let change: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher(change) }
    func updateNSView(_ view: Watcher, context: Context) {}

    final class Watcher: NSView {
        private let change: @MainActor (Bool) -> Void
        private var visible = false

        init(_ change: @escaping @MainActor (Bool) -> Void) {
            self.change = change
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(check), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            // SwiftUI may still be updating its views here.
            DispatchQueue.main.async { [weak self] in self?.check() }
        }

        @objc private func check() {
            let now = window?.occlusionState.contains(.visible) ?? false
            guard now != visible else { return }
            visible = now
            change(now)
        }
    }
}

private struct StatusPill: View {
    let text: String
    let on: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(on ? Theme.green : Color.secondary).frame(width: 8, height: 8)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

struct MotionChart: View {
    let title: String
    let explain: String
    let labels: [String]
    let colors: [Color]
    let points: [MotionMonitor.Point]

    var body: some View {
        let peak = max(0.05, points.map { max(abs($0.v.0), abs($0.v.1), abs($0.v.2)) }.max() ?? 0.05)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 12, weight: .semibold))
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 4) {
                        Circle().fill(colors[i]).frame(width: 7, height: 7)
                        Text(labels[i]).font(.system(size: 11)).foregroundStyle(colors[i])
                    }
                }
                Spacer()
                Text(String(format: "±%.2f", peak)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            Canvas { ctx, size in
                let mid = size.height / 2
                var axis = Path(); axis.move(to: CGPoint(x: 0, y: mid)); axis.addLine(to: CGPoint(x: size.width, y: mid))
                ctx.stroke(axis, with: .color(.primary.opacity(0.12)), lineWidth: 1)
                guard let last = points.last?.t else { return }
                let first = last - MotionMonitor.window
                for axisIndex in 0..<3 {
                    var path = Path()
                    for (n, p) in points.enumerated() {
                        let v = axisIndex == 0 ? p.v.0 : axisIndex == 1 ? p.v.1 : p.v.2
                        let pt = CGPoint(x: (p.t - first) / MotionMonitor.window * size.width,
                                         y: mid - v / peak * (mid - 4))
                        n == 0 ? path.move(to: pt) : path.addLine(to: pt)
                    }
                    ctx.stroke(path, with: .color(colors[axisIndex]), lineWidth: 1.5)
                }
            }
            .frame(height: 90)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            Text(explain).font(.caption).foregroundStyle(.secondary)
        }
    }
}


/// How much motion has been saved, and how many words motion alone gets right next to lips.
struct MotionProgress: View {
    let motion: Int
    let clips: Int
    let on: Bool
    let score: MotionScore?
    let lips: Double?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 20) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
                        VStack(spacing: 0) {
                            Text(ringValue).font(.system(size: 26, weight: .bold, design: .rounded))
                            Text(ringCaption).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(headline).font(.headline)
                        Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                HStack(spacing: 28) {
                    Fact(label: "Lips alone", value: lips.map { LipPercent.text($0) } ?? "Not checked yet")
                    Fact(label: "Motion alone", value: motionValue)
                    Fact(label: "Lips and motion", value: "Not combined")
                }
                Text("Scored only on dictations set aside for checking, never on ones it compared against. SilentType doesn't combine motion with lips: on its own, motion reads too few words to help.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var ringValue: String {
        if let m = score?.motionOnly { return "\(Int((m * 100).rounded()))%" }
        return "\(motion)"
    }

    private var ringCaption: String { score?.motionOnly != nil ? "of words" : "saved" }

    private var motionValue: String {
        guard let score else { return "Checking…" }
        if let m = score.motionOnly, let c = score.chance {
            return "\(Int((m * 100).rounded()))% (chance \(Int((c * 100).rounded()))%)"
        }
        return "Too little data"
    }

    private var headline: String {
        if motion == 0 { return on ? "No motion saved yet. Dictate with AirPods Pro in." : "Recording is off." }
        if let m = score?.motionOnly { return "Motion alone reads \(Int((m * 100).rounded()))% of your words" }
        return "\(motion) of your \(clips) learned dictations have motion saved"
    }

    private var detail: String {
        guard let score, motion > 0 else {
            return "Motion doesn't read words today. Recording it is optional and changes nothing about how you dictate."
        }
        if let c = score.chance {
            return "A random saved sentence would get \(Int((c * 100).rounded()))%, measured on \(score.setAside) dictations set aside. Motion doesn't read words today: dictation uses your voice and lips."
        }
        let need = MotionScore.minimumSetAside - score.setAside
        return "Too little data for a real score: \(score.setAside) of \(MotionScore.minimumSetAside) dictations set aside for checking (about 1 in 4). Roughly \(need * 4) more dictations with AirPods in. Motion doesn't read words today."
    }
}
