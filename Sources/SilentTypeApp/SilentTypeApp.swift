import AppKit
import Combine
import SwiftUI

@main
enum SilentTypeMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar app: no Dock icon
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = DictationEngine()
    private var overlay: Overlay?
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var windows: [Screen: NSWindow] = [:]
    private var watchers: Set<AnyCancellable> = []
    private var settingsWatch: Timer?

    enum Screen { case welcome, main }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LlamaRunner.install()
        overlay = Overlay(engine: engine)
        setUpStatusItem()
        engine.activate()

        // Pick up changes made by the `silenttype` command or an AI agent, and start the hotkey
        // as soon as Input Monitoring is granted.
        settingsWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.engine.reloadSettings()
                if !self.engine.hotkeyRunning && Permission.inputMonitoring.isGranted { self.engine.activate() }
            }
        }
        let forceWelcome = UserDefaults.standard.bool(forKey: "debugWelcome")
        if forceWelcome || !engine.settings.finishedWelcome || !Permission.allGranted { show(.welcome) } else { show(.main) }
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = MenuBarIcon.image(active: false)
        statusItem.button?.toolTip = "SilentType"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuView(engine: engine, open: { [weak self] screen in
            self?.popover.performClose(nil)
            self?.show(screen)
        }))

        engine.$phase.receive(on: RunLoop.main).sink { [weak self] phase in
            self?.statusItem.button?.image = MenuBarIcon.image(active: phase == .listening)
        }.store(in: &watchers)
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// Opens (or brings forward) one of the app's windows.
    func show(_ screen: Screen) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = windows[screen] {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window: NSWindow
        switch screen {
        case .welcome:
            window = makeWindow(WelcomeView(engine: engine, done: { [weak self] in
                self?.windows[.welcome]?.close()
            }), title: "Welcome to SilentType", hideTitle: true)
        case .main:
            window = makeWindow(MainWindow(engine: engine), title: "SilentType", hideTitle: false)
            window.styleMask.insert(.resizable)
            // A unified toolbar makes the sidebar sit under the window buttons, like Mail and Notes.
            let toolbar = NSToolbar(identifier: "SilentTypeMain")
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.contentMinSize = NSSize(width: 860, height: 600)
            let small = UserDefaults.standard.bool(forKey: "debugMinSize")
            window.setContentSize(small ? NSSize(width: 860, height: 600) : NSSize(width: 900, height: 660))
        }
        windows[screen] = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow<V: View>(_ view: V, title: String, hideTitle: Bool) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if hideTitle {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        window.isReleasedWhenClosed = false
        return window
    }
}
