import Combine
import SilentKit
import SwiftUI

/// First-run setup: what SilentType does, the three permissions, and a place to try it.
struct WelcomeView: View {
    @ObservedObject var engine: DictationEngine
    let done: () -> Void

    @State private var page = 0
    @State private var granted: Set<Permission> = []
    @State private var tryText = ""
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: intro
                case 1: permissions
                default: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.top, 36)

            footer
        }
        .frame(width: 640, height: 520)
        .background(alignment: .top) {
            Theme.accentDiagonal.opacity(0.10).frame(height: 220).mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
        }
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
    }

    // MARK: Pages

    private var intro: some View {
        VStack(spacing: 18) {
            BrandMark(size: 72)
            Text("Type without making a sound")
                .font(.system(size: 26, weight: .bold, design: .rounded))
            Text("SilentType reads your lips through your Mac's camera and types what you say, in any app. Perfect for open offices, late nights and meetings.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 460)
            Card { HowItWorks(keyName: engine.settings.dictationKey.short) }
                .padding(.top, 6)
            Label("Video is processed on this Mac. It is never recorded or uploaded.", systemImage: "lock.fill")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Three quick permissions").font(.system(size: 22, weight: .bold, design: .rounded))
            Text("macOS asks you to approve each one. If a switch in System Settings is already on, turn it off and on again.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            VStack(spacing: 10) {
                ForEach(Permission.allCases) { permission in
                    Card(padding: 14) {
                        HStack(spacing: 14) {
                            Image(systemName: permission.symbol)
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.accentDiagonal))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(permission.title).font(.system(size: 14, weight: .semibold))
                                Text(permission.why).font(.system(size: 12)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if granted.contains(permission) {
                                Label("Allowed", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.green)
                            } else {
                                Button("Allow") { Task { await permission.request(); refresh() } }
                                    .buttonStyle(PrimaryButtonStyle())
                            }
                        }
                    }
                }
            }
            if granted.contains(.inputMonitoring) && !engine.hotkeyRunning {
                Text("Input Monitoring takes effect after SilentType restarts.")
                    .font(.system(size: 12)).foregroundStyle(Theme.amber)
            }
        }
    }

    private var tryIt: some View {
        VStack(spacing: 16) {
            Text("Try it now").font(.system(size: 22, weight: .bold, design: .rounded))
            Text("Click in the box, face the camera, then **hold \(engine.settings.dictationKey.label)** and mouth a short sentence like “see you at the meeting”. Release the key to type it.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            TextEditor(text: $tryText)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(height: 120)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent, lineWidth: 1).opacity(0.5))
            VStack(alignment: .leading, spacing: 6) {
                tip("lightbulb", "Good light on your face helps more than anything else.")
                tip("mouth", "Move your lips clearly, as if talking to someone across a room.")
                tip("text.word.spacing", "Short sentences of 3 to 10 words work best.")
            }
            .frame(maxWidth: 480, alignment: .leading)
            if !engine.modelReady {
                Label(engine.modelStatus, systemImage: "hourglass").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 12)).foregroundStyle(.secondary)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            HStack(spacing: 6) {
                ForEach(0..<3) { i in
                    Capsule().fill(i == page ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.15)))
                        .frame(width: i == page ? 22 : 8, height: 8)
                }
            }
            Spacer()
            if page > 0 { Button("Back") { page -= 1 }.buttonStyle(QuietButtonStyle()) }
            Button(page == 2 ? "Done" : page == 0 ? "Get started" : "Continue") {
                if page < 2 {
                    page += 1
                } else {
                    engine.update { $0.finishedWelcome = true }
                    done()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.bar)
    }

    private func refresh() {
        granted = Set(Permission.allCases.filter(\.isGranted))
        if granted.contains(.inputMonitoring) && !engine.hotkeyRunning { engine.activate() }
    }
}
