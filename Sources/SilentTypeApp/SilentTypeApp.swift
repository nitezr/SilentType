import AppKit
import Combine
import LipReader
import QuartzCore
import SilentKit
import SwiftUI
import Vision

@main
enum SilentTypeMain {
    static func main() {
        if let dir = ProcessInfo.processInfo.environment["SILENTTYPE_RENDER_PILLS"] {
            MainActor.assumeIsolated { PillSnapshots.render(to: URL(fileURLWithPath: dir)) }
            return
        }
        if let dir = ProcessInfo.processInfo.environment["SILENTTYPE_RENDER_PAGES"] {
            MainActor.assumeIsolated { PageSnapshots.render(to: URL(fileURLWithPath: dir)) }
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SILENTTYPE_HEAR"] {
            Task.detached { await HearCheck.run(folder) }
            dispatchMain()
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_MEDIA_CHECK"] != nil {
            Task { @MainActor in await MediaCheck.run() }
            RunLoop.main.run()
        }
        if let folder = ProcessInfo.processInfo.environment["SILENTTYPE_VOICE_SCORE"] {
            Task.detached { await VoiceScoreCheck.run(folder) }
            dispatchMain()
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_CAMERA_CHECK"] != nil {
            CameraRun.run()
            return
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_LIP_EVAL"] != nil {
            MainActor.assumeIsolated { LipEval.run() }
            return
        }
        // Development aid: fetches the second lip reader the way Labs does, with no window.
        if ProcessInfo.processInfo.environment["SILENTTYPE_SECOND_FETCH"] != nil {
            Task.detached {
                do {
                    try await LipModelPackage.second.install { _ in }
                    print("second reader installed: \(LipModelPackage.second.installed)")
                } catch { print("second reader: \(error.localizedDescription)") }
                exit(0)
            }
            dispatchMain()
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_TUNE_CHECK"] != nil {
            MainActor.assumeIsolated { TuneCheck.run() }
            return
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_TUNE_NOW"] != nil {
            Task.detached { await TuneNow.run() }
            dispatchMain()
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_TUNE_MEMORY"] != nil {
            TuneMemory.run()
            return
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_TUNE_TRIAL"] != nil {
            TuneTrial.run()
            return
        }
        if ProcessInfo.processInfo.environment["SILENTTYPE_QUIT_CHECK"] != nil {
            MainActor.assumeIsolated { QuitCheck.run() }
            return
        }
        // Before AppDelegate, which starts loading the models.
        ModelCache.clearIfLarge()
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
    private lazy var autoTuner = AutoTuner(engine: engine)
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var windows: [Screen: NSWindow] = [:]
    private var watchers: Set<AnyCancellable> = []
    private var settingsWatch: Timer?

    /// `.settings` opens the main window on its Settings page.
    enum Screen { case welcome, main, settings }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { LlamaRunner.quit() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LlamaRunner.install()
        overlay = Overlay(engine: engine)
        setUpMainMenu()
        setUpStatusItem()
        engine.activate()
        autoTuner.start()
        NotificationCenter.default.addObserver(forName: .openMainWindow, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(.main) }
        }

        // Pick up changes made by the `silenttype` command or an AI agent, and start the hotkey
        // as soon as Input Monitoring is granted.
        settingsWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.engine.reloadSettings()
                if !self.engine.hotkeyRunning && Permission.inputMonitoring.isGranted { self.engine.activate() }
            }
        }
        // debugAppearance (light/dark) forces an appearance, for design screenshots.
        if let look = UserDefaults.standard.string(forKey: "debugAppearance") {
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
        }
        let forceWelcome = UserDefaults.standard.bool(forKey: "debugWelcome")
        // debugMain opens the main window regardless of permissions (for design screenshots).
        let forceMain = UserDefaults.standard.bool(forKey: "debugMain")
        if !forceMain && (forceWelcome || !engine.settings.finishedWelcome || !Permission.allGranted) { show(.welcome) } else { show(.main) }
    }

    /// Opening SilentType again (Finder, Spotlight, Launchpad, `open -a`) while it is running
    /// brings up the main window. Without this the app looked dead whenever the menu bar icon
    /// was hidden, e.g. behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { show(.main) }
        return true
    }

    /// A menu bar app has no menu of its own, so ⌘, (Settings), ⌘W, ⌘Q and the edit keys
    /// (⌘C, ⌘V, ⌘A, ⌘Z in text fields) did nothing. This main menu is active whenever one of
    /// our windows is in front.
    private func setUpMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "SilentType")
        appMenu.addItem(withTitle: "About SilentType", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SilentType", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SilentType", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }

    @objc private func openSettings() { show(.settings) }

    /// The app that was in front before the menu bar popover opened.
    private var cameFrom: NSRunningApplication?

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A fixed autosave name keeps the icon's place, and isVisible brings it back if it was
        // dragged out of the menu bar.
        statusItem.autosaveName = "SilentTypeStatusItem"
        statusItem.isVisible = true
        statusItem.button?.image = MenuBarIcon.image(active: false)
        statusItem.button?.toolTip = "SilentType"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuView(engine: engine, open: { [weak self] screen in
            self?.popover.performClose(nil)
            self?.show(screen)
        }, pasteLast: { [weak self] in
            guard let self else { return }
            self.popover.performClose(nil)
            self.engine.pasteLast(into: self.cameFrom)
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
            // Remember where you were, so Paste last can go back there.
            if let front = NSWorkspace.shared.frontmostApplication, front != .current { cameFrom = front }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// Opens (or brings forward) one of the app's windows.
    func show(_ screen: Screen) {
        NSApp.activate(ignoringOtherApps: true)
        if screen == .settings {
            show(.main)
            // On the next turn of the run loop, so a just-created window is listening.
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .openMainPage, object: MainWindow.Page.settings.rawValue)
            }
            return
        }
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
        case .settings:
            return
        case .main:
            window = makeWindow(MainWindow(engine: engine), title: "SilentType", hideTitle: false)
            window.styleMask.insert(.resizable)
            // No toolbar: each page draws its own title, and the sidebar runs up under the window
            // buttons, so the top of the window is one seamless surface.
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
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


extension Notification.Name {
    /// Asks the main window to switch pages; `object` is a `MainWindow.Page` raw value.
    static let openMainPage = Notification.Name("SilentTypeOpenMainPage")
    static let openModelsSection = Notification.Name("SilentTypeOpenModelsSection")
    static let openMainWindow = Notification.Name("SilentTypeOpenMainWindow")
}

/// Development aid: draws every pill style to PNGs (`SILENTTYPE_RENDER_PILLS=<folder>`), then quits.
@MainActor
enum PillSnapshots {
    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let phases: [(String, DictationEngine.Phase, String?)] = [
            ("listening", .listening, "Let's meet at four tomorrow"),
            ("typed", .typed("Let's meet at 4 tomorrow."), "Let's meet at 4 tomorrow."),
            ("problem", .problem(Typer.accessibilityMessage), Typer.accessibilityMessage),
        ]
        for style in PillStyle.allCases {
            for (name, phase, label) in phases {
                let state = PillState(phase: phase, level: 0.6, label: [.compact, .cameraOnly].contains(style) && phase == .listening ? nil : label,
                                      mouth: sampleMouth(), watchingLips: true, faceVisible: true, silent: false,
                                      warned: false, handsFree: false, keyLabel: "Right Shift ⇧")
                let actions = PillActions(cancel: {}, finish: {}, problem: name == "problem" ? ("Open Settings", {}) : nil)
                let view = PillView(style: style, state: state, actions: actions).padding(24).background(Theme.backdrop)
                save(view, dir.appendingPathComponent("pill-\(style.rawValue)-\(name).png"))
            }
        }
        let grid = LazyVGrid(columns: [GridItem(.fixed(300), spacing: 12), GridItem(.fixed(300), spacing: 12)], spacing: 12) {
            ForEach(PillStyle.allCases, id: \.self) { s in
                PillStyleCard(style: s, selected: s == .classic, keyLabel: "Right Shift ⇧") {}
            }
        }.padding(20).background(Color(nsColor: .windowBackgroundColor))
        save(grid, dir.appendingPathComponent("pill-settings.png"))

        var d = SilentKit.Dictation(mode: "voice", raw: ["um so lets meet at four tomorrow near the cafe"],
                                    text: "So let's meet at 4 tomorrow near the café.", engine: "S1-mini", app: "Notes")
        d.speechSeconds = 0.42; d.cleanupSeconds = 0.9; d.fellBack = false
        save(DictationCompare(d: d, close: {}, delete: {}).background(Color(nsColor: .windowBackgroundColor)),
             dir.appendingPathComponent("history-compare.png"))

        // Scores that land on grid lines, so a bar that misses its line is easy to see.
        let checks = [(0.25, false), (0.33, true), (0.5, true), (0.1, true)].enumerated().map { i, c in
            LipReadiness(date: Date(), clips: 50 + i * 10, wordAccuracy: c.0, adapter: c.1)
        }
        save(AccuracyChart(points: checks).frame(width: 560, height: 150).padding(20).background(Color(nsColor: .windowBackgroundColor)),
             dir.appendingPathComponent("lip-accuracy-chart.png"))

        let found = Corrections.Found(from: "pria", to: "Priya", corrected: "Send it to Priya tomorrow.")
        save(CorrectionCard(found: found, learned: false, add: {}, dismiss: {}).padding(20).background(Theme.backdrop),
             dir.appendingPathComponent("correction-prompt.png"))

        let engine = DictationEngine()
        save(LearningPage(engine: engine).padding(24).frame(width: 760).background(Color(nsColor: .windowBackgroundColor)),
             dir.appendingPathComponent("lip-learning.png"))
        let lines = PracticeBuilder.lines(count: 20, dictations: [], terms: ["SilentType", "Priya"])
        for (name, phase) in [("ready", PracticeSession.Phase.ready), ("reading", .reading), ("again", .again(.different)), ("done", .done)] {
            let practice = PracticeSession(engine: engine, lines: lines, showing: phase, mouth: sampleMouth())
            save(PracticeSheet(session: practice, close: {}).background(Color(nsColor: .windowBackgroundColor)),
                 dir.appendingPathComponent("practice-\(name).png"))
        }
        for (name, phase) in [("ready", PracticeSession.Phase.ready), ("again", .again(.still)), ("done", .done)] {
            let practice = PracticeSession(engine: engine, lines: lines, showing: phase, mouth: sampleMouth(), silently: true)
            save(PracticeSheet(session: practice, silently: true, close: {}).background(Color(nsColor: .windowBackgroundColor)),
                 dir.appendingPathComponent("practice-silent-\(name).png"))
        }
    }

    private static func save<V: View>(_ view: V, _ url: URL) {
        let r = ImageRenderer(content: view)
        r.scale = 2
        guard let cg = r.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// A soft grey oval, standing in for a mouth picture.
    static func sampleMouth() -> CGImage? {
        let side = 96
        var px = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side { for x in 0..<side {
            let dx = Double(x - side / 2) / 30, dy = Double(y - side / 2) / 14
            let d = dx * dx + dy * dy
            px[y * side + x] = UInt8(max(40, min(200, 170 - (d < 1 ? 110 * (1 - d) : 0) + Double(y) * 0.3)))
        } }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}


/// Development aid: draws the main pages, the setup steps and the menu to PNGs at the smallest
/// window size, light and dark (`SILENTTYPE_RENDER_PAGES=<folder>`), then quits. The windows sit
/// far off screen and never take focus. Point SILENTTYPE_HOME at sample data first.
@MainActor
enum PageSnapshots {
    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            let engine = DictationEngine()
            for (look, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                app.appearance = NSAppearance(named: name)
                for page in MainWindow.Page.main {
                    await save(MainWindow(engine: engine, page: page), NSSize(width: 860, height: 760), dir.appendingPathComponent("\(look)-\(page.rawValue).png"))
                }
                UserDefaults.standard.set("lips", forKey: "debugModelsTab")
                await save(MainWindow(engine: engine, page: .models), NSSize(width: 860, height: 760), dir.appendingPathComponent("\(look)-models-lips.png"))
                UserDefaults.standard.removeObject(forKey: "debugModelsTab")
                await save(MainWindow(engine: engine, page: .learning), NSSize(width: 860, height: 1900), dir.appendingPathComponent("\(look)-learning-tall.png"))
                // Tall enough to show the voice score under the models.
                await save(MainWindow(engine: engine, page: .models), NSSize(width: 860, height: 1300), dir.appendingPathComponent("\(look)-models-tall.png"))
                for (name, phase) in [("ready", VoiceScoreSession.Phase.ready), ("again", .again(.different)), ("done", .done)] {
                    let session = VoiceScoreSession(engine: engine, installed: [], showing: phase, score: VoiceScore.load())
                    await save(VoiceScoreSheet(session: session, preview: true, close: {}), nil, dir.appendingPathComponent("\(look)-voice-score-\(name).png"))
                }
                for tab in ["General", "Shortcuts", "Privacy"] {
                    UserDefaults.standard.set(tab, forKey: "debugSettingsTab")
                    await save(MainWindow(engine: engine, page: .settings), NSSize(width: 860, height: 900), dir.appendingPathComponent("\(look)-settings-\(tab.lowercased()).png"))
                }
                UserDefaults.standard.removeObject(forKey: "debugSettingsTab")
                let ai = await AIChoices.load(engine.settings)
                await save(PromptEditor(engine: engine, preset: PromptPreset(name: "", instruction: ""), ai: ai), nil, dir.appendingPathComponent("\(look)-prompt-new.png"))
                if let p = engine.settings.prompts.first(where: { $0.shortcut != nil }) ?? engine.settings.prompts.first {
                    await save(PromptEditor(engine: engine, preset: p, ai: ai), nil, dir.appendingPathComponent("\(look)-prompt-edit.png"))
                }
                await save(AppModeSheet(engine: engine, target: .app("com.apple.mail")), nil, dir.appendingPathComponent("\(look)-app-mode.png"))
                await save(MenuView(engine: engine, open: { _ in }), nil, dir.appendingPathComponent("\(look)-menu.png"))
                for step in WelcomeView.Step.allCases {
                    UserDefaults.standard.set(step.rawValue, forKey: "welcomeStep")
                    await save(WelcomeView(engine: engine, done: {}), NSSize(width: 760, height: 600), dir.appendingPathComponent("\(look)-setup-\(step.rawValue).png"))
                }
                UserDefaults.standard.removeObject(forKey: "welcomeStep")
            }
            exit(0)
        }
        app.run()
    }

    private static func save<V: View>(_ view: V, _ size: NSSize?, _ url: URL) async {
        let host = NSHostingView(rootView: view)
        let frame = NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size ?? host.fittingSize)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        try? await Task.sleep(for: .seconds(0.7))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            // The window's own background isn't part of its content, so paint it first.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                host.bounds.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.close()
    }
}

/// Development aid: transcribes every audio file in a folder (`SILENTTYPE_HEAR=<folder>`) with the
/// chosen voice model: as heard at first, after the wrong-language check, and with your vocabulary.
enum HearCheck {
    static func run(_ folder: String) async {
        let settings = Settings.load()
        let speech = SpeechEngine()
        await speech.prepare(model: settings.voiceModel, language: settings.primaryLanguage)
        print("model \(await speech.activeModel ?? "none"), language \(settings.primaryLanguage)")
        let words = Vocabulary.load().allTerms
        let files = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []
        for file in files.sorted(by: { $0.path < $1.path }) {
            guard let samples = try? AudioRecorder.load(file) else { continue }
            let first = (try? await speech.transcribe(samples)) ?? "failed"
            let start = Date()
            let heard = (try? await speech.hear(samples)) ?? "failed"
            print("\(file.lastPathComponent)\n   first: \(first)\n   typed: \(heard)  (\(String(format: "%.2f", Date().timeIntervalSince(start))) s)")
            await speech.setVocabulary(words)
            let again = Date()
            let biased = (try? await speech.transcribe(samples)) ?? "failed"
            print("   words: \(biased)  (\(String(format: "%.2f", Date().timeIntervalSince(again))) s, \(words.count) words)")
            await speech.setVocabulary([])
        }
        exit(0)
    }
}

/// Development aid: runs the voice score on recordings of the test sentences instead of the
/// microphone (`SILENTTYPE_VOICE_SCORE=<folder>` with 01.wav, 02.wav and so on), on every installed model.
enum VoiceScoreCheck {
    static func run(_ folder: String) async {
        let settings = Settings.load()
        let readings: [VoiceScorer.Reading] = VoiceScore.testSentences.enumerated().compactMap { i, sentence in
            let file = URL(fileURLWithPath: folder).appendingPathComponent(String(format: "%02d.wav", i + 1))
            return (try? AudioRecorder.load(file)).map { .init(sentence: sentence, samples: $0) }
        }
        let installed = await MainActor.run { VoiceDownloads().installed }
        var models: [VoiceScore.Model] = []
        for id in installed.sorted() {
            let start = Date()
            guard let m = await VoiceScorer.score(readings, model: id, language: settings.primaryLanguage, vocabulary: Vocabulary.load()) else {
                print("\(id): not scored")
                continue
            }
            models.append(m)
            print("\(id): \(m.percent), \(m.wrong) of \(m.words) words wrong, \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            for miss in m.misses { print("   read:  \(miss.sentence)\n   heard: \(miss.heard)") }
        }
        try? VoiceScore(date: Date(), sentences: readings.count, models: models).save()
        exit(0)
    }
}

/// Development aid: scores every saved clip with the lip model and prints one line per clip
/// (`SILENTTYPE_LIP_EVAL=1`), so we can see which recordings the model reads well.
/// `SILENTTYPE_LIP_SECOND=1` adds the second reader, if it's downloaded.
@MainActor
enum LipEval {
    static func run() {
        guard let folder = DictationEngine.lipModelFolder(),
              let network = try? CoreMLLipNetwork(folder: folder, personalEncoder: ProcessInfo.processInfo.environment["SILENTTYPE_LIP_GENERAL"] == nil ? DictationEngine.personalFolder() : nil) else { print("no lip model"); return }
        let reader = LipReader(network: network, tokens: network.tokens)
        // Scores clips split the way live words are, to compare with reading them whole.
        if ProcessInfo.processInfo.environment["SILENTTYPE_LIP_SPLIT"] != nil { reader.lengths = .live }
        if ProcessInfo.processInfo.environment["SILENTTYPE_LIP_SECOND"] != nil {
            let start = Date()
            guard let flare = try? FlareNetwork(folder: Store.modelsFolder), let second = SecondReader(flare, first: network.tokens) else { print("no second reader"); return }
            reader.second = second
            print(String(format: "second reader opened in %.1f s", Date().timeIntervalSince(start)))
        }
        var times: [Double] = []
        for clip in ClipStore.all() {
            guard let frames = ClipStore.frames(clip) else { continue }
            let start = Date()
            guard let input = ClipBuilder.clip(fromStored: frames, face: ClipStore.face(clip), count: clip.frameCount),
                  let best = autoreleasepool(invoking: { () -> String? in
                      do { return try reader.read(input).first?.text } catch { print("\(clip.id): \(error)"); return nil }
                  }) else { continue }
            times.append(Date().timeIntervalSince(start))
            let score = Learning.wordAccuracy(reference: clip.label, hypothesis: best)
            print(String(format: "%@\t%.2f\t%@\t%@", clip.date.ISO8601Format(), score, clip.label, best))
        }
        times.sort()
        if let longest = times.last {
            print(String(format: "%d clips, %.2f s typical, %.2f s longest", times.count, times[times.count / 2], longest))
        }
    }
}

/// Development aid: runs the camera for a few seconds, widescreen and then tall, and prints the
/// picture's size and where your face is in it (`SILENTTYPE_CAMERA_CHECK=1`). Saves no pictures.
/// Start it with `open --env`, so macOS uses SilentType's own camera permission.
enum CameraRun {
    static func run() {
        for wide in [true, false] {
            let camera = Camera()
            camera.widescreen = wide
            let lock = NSLock()
            var size = "", crops = 0, missed = 0, cut = 0, first: Double?, last = 0.0
            var faces: [CGRect] = []
            let start = CACurrentMediaTime()
            camera.onBuffer = { buffer in
                let request = VNDetectFaceRectanglesRequest()
                let count = lock.withLock { crops + missed }
                if count % 15 == 0 { try? VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request]) }
                lock.withLock {
                    size = "\(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer))"
                    last = CACurrentMediaTime()
                    if first == nil { first = last }
                    if let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) { faces.append(face.boundingBox) }
                }
            }
            camera.onCrop = { crop in
                lock.withLock {
                    if let crop { crops += 1; if crop.cutOff != nil { cut += 1 } } else { missed += 1 }
                }
            }
            do { try camera.start(deviceID: SilentKit.Settings.load().cameraID, face: true) } catch { print(error.localizedDescription) }
            Thread.sleep(forTimeInterval: 4)
            camera.stop()
            Thread.sleep(forTimeInterval: 1)
            lock.withLock {
                print("\(wide ? "widescreen" : "tall"): \(size), first frame \(String(format: "%.2f", (first ?? 0) - start)) s, "
                    + "\(String(format: "%.1f", Double(crops + missed) / max(0.1, last - (first ?? 0)))) fps, mouth in \(crops), missed \(missed), cut off \(cut)")
                for f in faces { print(String(format: "  face x %.3f y %.3f w %.3f h %.3f", f.minX, f.minY, f.width, f.height)) }
            }
        }
    }
}

/// Development aid: loads built-in S1-mini, cleans a sentence, then quits the way the app does, with
/// no window (`SILENTTYPE_QUIT_CHECK=1`). `=0.5` quits half a second into a
/// long cleanup and says whether it was still going, and `=skip`
/// leaves the model loaded, which is how the app used to crash.
@MainActor
enum QuitCheck {
    private final class Delegate: NSObject, NSApplicationDelegate {
        let mode: String
        /// Seconds into a long cleanup to quit. nil waits for a short one to finish.
        let delay: Double?
        private var finished = false
        init(mode: String) {
            self.mode = mode
            delay = mode == "1" ? nil : Double(mode)
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            LlamaRunner.install()
            guard let cleanup = BuiltInS1Cleanup() else { print("S1-mini isn't downloaded"); exit(1) }
            let long = Array(repeating: "um so can you send me the uh the deck before the meeting tomorrow", count: 30).joined(separator: " ")
            let request = CleanupRequest(source: .speech, candidates: [delay != nil ? long : "um can you send me the deck"], words: [])
            let work = Task {
                let cleaned = (try? await cleanup.clean(request)) != nil
                finished = true
                return cleaned
            }
            Task {
                if let delay {
                    try? await Task.sleep(for: .seconds(delay))
                    print(finished ? "cleanup already finished" : "still cleaning")
                } else {
                    print("cleaned: \(await work.value)")
                }
                print("quitting")
                NSApp.terminate(nil)
            }
        }

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            mode == "skip" ? .terminateNow : LlamaRunner.quit()
        }
    }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let app = NSApplication.shared
        let delegate = Delegate(mode: ProcessInfo.processInfo.environment["SILENTTYPE_QUIT_CHECK"] ?? "")
        app.delegate = delegate
        app.setActivationPolicy(.prohibited)
        app.run()
    }
}

/// Development aid: checks that the trainer's network matches Core ML's on saved clips
/// (`SILENTTYPE_TUNE_CHECK=1`), before and after learning, and prints how long each part takes.
@MainActor
enum TuneCheck {
    static func run() {
        do {
            guard let folder = DictationEngine.lipModelFolder() else { print("no lip model"); return }
            let start = Date()
            func mark(_ what: String) { print(String(format: "%6.1fs  %@", Date().timeIntervalSince(start), what)) }
            let general = try CoreMLLipNetwork(folder: folder)
            guard let pieces = PieceEncoder(tokens: general.tokens) else { print("unknown vocabulary"); return }
            let trainer = try LipTrainer(folder: folder)
            mark("loaded")
            var samples: [(MouthClip, LipTrainer.Sample)] = []
            for clip in ClipStore.all().filter(\.readable) where [225, 238, 263, 90].contains(clip.frameCount) {
                guard let frames = ClipStore.frames(clip), let input = ClipBuilder.clip(fromStored: frames, count: clip.frameCount),
                      let tokens = pieces.encode(clip.label) else { continue }
                samples.append((input, try trainer.sample(input, tokens: tokens)))
                mark("front-end \(clip.frameCount) frames, \(tokens.count) pieces")
            }
            for (input, sample) in samples {
                mark("general: difference \(try trainer.difference(sample, input, general)), loss \(try trainer.loss(sample))")
            }
            for round in 1...4 {
                for (_, sample) in samples { mark("round \(round): loss \(try trainer.learn(sample))") }
            }
            let tuned = FileManager.default.temporaryDirectory.appendingPathComponent("tune-check/LipEncoder.mlmodelc")
            try? FileManager.default.createDirectory(at: tuned.deletingLastPathComponent(), withIntermediateDirectories: true)
            try trainer.save(to: tuned)
            mark("saved")
            let personal = try CoreMLLipNetwork(folder: folder, personalEncoder: tuned.deletingLastPathComponent())
            for (input, sample) in samples {
                mark("tuned: difference \(try trainer.difference(sample, input, personal)), from general \(try trainer.difference(sample, input, general)), loss \(try trainer.loss(sample))")
            }
            try? FileManager.default.removeItem(at: tuned.deletingLastPathComponent())
        } catch { print("failed: \(error)") }
    }
}

/// Development aid for choosing tuning settings (`SILENTTYPE_TUNE_TRIAL="rounds=5 lr=3e-4 rank=4; rounds=10"`):
/// for each set, tunes four times, each time leaving out a different quarter of the saved dictations,
/// so every dictation is scored by a model that never learned from it. Installs nothing.
enum TuneTrial {
    static func run() {
        do {
            setvbuf(stdout, nil, _IOLBF, 0)
            guard let folder = DictationEngine.lipModelFolder() else { print("no lip model"); return }
            let general = try CoreMLLipNetwork(folder: folder)
            guard let pieces = PieceEncoder(tokens: general.tokens) else { print("unknown vocabulary"); return }
            let clips = ClipStore.all().filter { $0.readable && !$0.silent && $0.practice != true && $0.frameCount <= 512 }
            var inputs: [String: MouthClip] = [:]
            for c in clips { if let f = ClipStore.frames(c) { inputs[c.id] = ClipBuilder.clip(fromStored: f, count: c.frameCount) } }
            // Repeated sentences share a quarter.
            var quarter: [String: Int] = [:]
            for (i, c) in clips.enumerated() where quarter[c.label.lowercased()] == nil { quarter[c.label.lowercased()] = i % 4 }
            // Practice is only for learning, and never for a quarter that has the same sentence.
            let practice = ClipStore.all().filter { $0.readable && !$0.silent && $0.practice == true && $0.frameCount <= 512 }
            var tokenLimit = BeamSearch.Options().maxTokens

            func score(_ network: CoreMLLipNetwork, _ test: [LipClip]) -> [String: Double] {
                let reader = LipReader(network: network, tokens: network.tokens)
                reader.options.maxTokens = tokenLimit
                return Dictionary(uniqueKeysWithValues: test.compactMap { c in
                    autoreleasepool { inputs[c.id].map { (c.id, Learning.wordAccuracy(reference: c.label, hypothesis: (try? reader.read($0))?.first?.text ?? "")) } }
                })
            }
            // `later` leaves out what the model tuned on 19 December learned from.
            let first = Set(clips.enumerated().filter { $0.offset < 56 && $0.offset % 4 != 3 }.map(\.element.id))
            func report(_ name: String, _ scores: [String: Double]) {
                let all = Array(scores.values), later = scores.filter { !first.contains($0.key) }.map(\.value)
                print(String(format: "RESULT %@: all %.1f%% (%d), later %.1f%% (%d)", name, 100 * all.reduce(0, +) / Double(all.count), all.count,
                             100 * later.reduce(0, +) / Double(later.count), later.count))
            }
            let base = score(general, clips)
            report("general", base)
            tokenLimit = 120
            report("general, up to 120 pieces", score(general, clips))
            if let personal = DictationEngine.personalFolder() {
                report("in use", score(try CoreMLLipNetwork(folder: folder, personalEncoder: personal), clips))
            }

            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("tune-trial", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            for spec in ProcessInfo.processInfo.environment["SILENTTYPE_TUNE_TRIAL"]!.split(separator: ";") {
                let values = Dictionary(uniqueKeysWithValues: spec.split(separator: " ").map { $0.split(separator: "=") }.map { (String($0[0]), Double($0[1])!) })
                var options = LipTrainer.Options()
                options.rank = Int(values["rank"] ?? Double(options.rank))
                options.learningRate = Float(values["lr"] ?? Double(options.learningRate))
                let rounds = Int(values["rounds"] ?? Double(LipTuner.rounds)), views = Int(values["views"] ?? 1)
                let start = Date()
                let trainer = try LipTrainer(folder: folder, options: options)
                var samples: [String: [LipTrainer.Sample]] = [:]
                let most = Int(values["clips"] ?? 0), withPractice = values["practice"] != 0
                for c in clips + (withPractice ? practice : []) {
                    guard let frames = ClipStore.frames(c), let tokens = pieces.encode(c.label) else { continue }
                    samples[c.id] = (0..<views).compactMap { v in
                        autoreleasepool { ClipBuilder.clip(fromStored: frames, count: c.frameCount, view: v).flatMap { try? trainer.sample($0, tokens: tokens) } }
                    }
                }
                var scores: [String: Double] = [:]
                for fold in 0..<4 {
                    trainer.reset()
                    var random = SeededRandom(seed: 1)
                    let own = Set(clips.filter { quarter[$0.label.lowercased()] == fold }.map { Learning.words($0.label) })
                    var pool = (clips + (withPractice ? practice : [])).filter { !own.contains(Learning.words($0.label)) }.shuffled(using: &random)
                    if most > 0 { pool = Array(pool.prefix(most)) }
                    let train = pool.compactMap { samples[$0.id] }
                    print("fold \(fold): learning from \(train.count)")
                    for _ in 0..<rounds {
                        for s in train.shuffled(using: &random) where !s.isEmpty { try autoreleasepool { _ = try trainer.learn(s.randomElement(using: &random)!.blinking(using: &random)) } }
                    }
                    let out = scratch.appendingPathComponent("\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                    try trainer.save(to: out.appendingPathComponent("LipEncoder.mlmodelc"))
                    let copies = ModelCache.copies()
                    let network = try CoreMLLipNetwork(folder: folder, personalEncoder: out)
                    let extra = ModelCache.copies().subtracting(copies)
                    defer { ModelCache.remove(extra) }
                    scores.merge(score(network, clips.filter { quarter[$0.label.lowercased()] == fold })) { a, _ in a }
                    try? FileManager.default.removeItem(at: out)
                }
                let wins = scores.filter { $0.value > base[$0.key]! + 0.001 }.count, losses = scores.filter { $0.value < base[$0.key]! - 0.001 }.count
                report("\(spec.trimmingCharacters(in: .whitespaces)) [better on \(wins), worse on \(losses), \(Int(Date().timeIntervalSince(start)))s]", scores)
            }
        } catch { print("failed: \(error)") }
    }
}

/// Development aid: the same tuning as the Tune to my lips button, without the window
/// (`SILENTTYPE_TUNE_NOW=1`). Installs the model if it's better, so point SILENTTYPE_HOME at a copy.
enum TuneNow {
    static func run() async {
        do {
            guard let folder = DictationEngine.lipModelFolder() else { print("no lip model"); exit(1) }
            let start = Date()
            let result = try await LipTuner.run(folder: folder, state: Learning.load(), busy: { false }) { _ in }
            var state = Learning.load()
            state.lastTuning = result
            Learning.save(state)
            print("done in \(Int(Date().timeIntervalSince(start)))s, most memory \(LipTrainer.memoryPeak / 1_048_576) MB: \(result)")
            exit(0)
        } catch {
            print("failed: \(error)")
            exit(1)
        }
    }
}

/// Development aid: how much memory learning takes for each clip length (`SILENTTYPE_TUNE_MEMORY=1`).
enum TuneMemory {
    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        func mark(_ what: String) {
            let used = LipTrainer.memoryInUse
            print(String(format: "%6d MB, most %6d MB  %@", used / 1_048_576, LipTrainer.memoryPeak / 1_048_576, what))
            if used > 5 << 30 { print("too much, stopping"); exit(1) }
        }
        do {
            guard let folder = DictationEngine.lipModelFolder() else { print("no lip model"); return }
            mark("start")
            let trainer = try LipTrainer(folder: folder)
            mark("trainer")
            var network: CoreMLLipNetwork? = try CoreMLLipNetwork(folder: folder)
            var samples: [LipTrainer.Sample] = [], inputs: [MouthClip] = []
            for clip in ClipStore.all().filter({ $0.readable && !$0.silent }) {
                autoreleasepool {
                    guard let frames = ClipStore.frames(clip), let input = ClipBuilder.clip(fromStored: frames, count: clip.frameCount),
                          let sample = try? trainer.sample(input, tokens: Array(repeating: 100, count: 20)) else { return }
                    samples.append(sample)
                    if inputs.count < 3 { inputs.append(input) }
                }
            }
            mark("front-end, \(samples.count) clips")
            trainer.finishSampling()
            mark("front-end freed")
            for (sample, input) in zip(samples, inputs) {
                print("  \(sample.frames) frames, difference from Core ML: \(try trainer.difference(sample, input, network!))")
            }
            network = nil
            mark("compared with Core ML")
            guard let long = samples.max(by: { $0.frames < $1.frames }) else { return }
            for frames in [120, 250, 500, 120] {
                let features = (0..<(frames * 512)).map { long.features[$0 % long.features.count] }
                let sample = LipTrainer.Sample(features: features, frames: frames, tokens: Array(repeating: 100, count: min(90, frames / 5)))
                let start = Date()
                for _ in 0..<3 { try trainer.learn(sample) }
                mark("learned \(frames) three times in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            }
            autoreleasepool { trainer.forgetGraphs() }
            mark("graphs dropped")
            let sizes = [128, 256, 512].map { size in samples.filter { $0.frames <= size && $0.frames > (size == 128 ? 0 : size / 2) }.count }
            print("  clips up to 128, 256 and 512 frames: \(sizes)")
            let start = Date()
            for sample in samples { try trainer.learn(sample) }
            mark("one round over \(samples.count) clips in \(Int(Date().timeIntervalSince(start))) s")
        } catch { print("failed: \(error)") }
    }
}
