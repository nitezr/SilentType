import Combine
import CoreMotion
import SilentKit
import SwiftUI

/// Streams AirPods motion for the live charts on the AirPods page. Runs only while the page is open.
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

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "airpodspro").font(.system(size: 38)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Motion learning").font(.title2.bold())
                    Text("AirPods Pro have motion sensors. When you talk or mouth words, your jaw moves the earbuds very slightly. Like your lips, that motion is saved with every voice dictation and labelled with what you said, so SilentType can learn to read it.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                StatusPill(text: statusText, on: monitor.streaming)
            }

            MotionProgress(motion: ClipStore.motionCount, clips: ClipStore.count, on: engine.settings.airpodsMotion)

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

            Text("Motion is read only while this page is open or while you dictate with the switch on. It never leaves this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { monitor.begin() }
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


/// How much motion has been saved so far, and what happens with it.
struct MotionProgress: View {
    let motion: Int
    let clips: Int
    let on: Bool
    static let goal = 200

    var body: some View {
        Card {
            HStack(alignment: .center, spacing: 20) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: min(1, Double(motion) / Double(Self.goal)))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(motion)").font(.system(size: 26, weight: .bold, design: .rounded))
                        Text("of \(Self.goal)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline).font(.headline)
                    Text("At about \(Self.goal) dictations SilentType measures three silent readers: lips only, motion only, and lips plus motion. You can go silent with whichever reads you best. Motion alone may stay weaker than lips; the measured score decides.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var headline: String {
        if motion == 0 { return on ? "No motion saved yet. Dictate with AirPods Pro in." : "Recording is off." }
        return "\(motion) of your \(clips) learned dictations have motion saved"
    }
}
