import AppKit
import CoreGraphics
import LipReader
import SilentKit

/// The whole dictation flow: hold the key → watch your lips → read them → tidy the text → type it.
@MainActor
final class DictationEngine: ObservableObject {
    enum Phase: Equatable {
        case idle
        case watching          // key held, camera on
        case reading           // lip model running
        case polishing         // cleanup engine running
        case typed(String)
        case problem(String)
    }

    @Published private(set) var phase: Phase = .idle
    /// The latest mouth crop, so the preview can show what the camera sees.
    @Published private(set) var mouth: CGImage?
    @Published private(set) var faceVisible = false
    @Published private(set) var modelStatus = "Loading the lip-reading model…"
    @Published private(set) var modelReady = false
    @Published private(set) var lastEngine: String?
    @Published var settings = SilentKit.Settings.load()

    private let camera = Camera()
    private let hotkey = Hotkey()
    private var reader: LipReader?
    private var clip = ClipBuilder()
    private var recording = false
    private var startedAt = Date()
    private var resetWork: DispatchWorkItem?

    init() {
        camera.onCrop = { [weak self] crop in
            Task { @MainActor in self?.receive(crop) }
        }
        hotkey.onPress = { [weak self] in self?.begin() }
        hotkey.onRelease = { [weak self] in self?.finish() }
        hotkey.onCancel = { [weak self] in self?.cancel() }
        loadModel()
    }

    var hotkeyRunning: Bool { hotkey.isRunning }

    /// Starts listening for the key. Safe to call again after a permission is granted.
    func activate() {
        hotkey.key = settings.dictationKey
        if !hotkey.isRunning { hotkey.start() }
        objectWillChange.send()
    }

    func update(_ change: (inout SilentKit.Settings) -> Void) {
        change(&settings)
        try? settings.save()
        hotkey.key = settings.dictationKey
    }

    /// Re-reads settings written by the `silenttype` command or an AI agent.
    func reloadSettings() {
        let fresh = SilentKit.Settings.load()
        if fresh != settings { settings = fresh; hotkey.key = fresh.dictationKey }
    }

    // MARK: Model

    static func modelFolder() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["SILENTTYPE_MODELS"] { candidates.append(URL(fileURLWithPath: env)) }
        if let res = Bundle.main.resourceURL { candidates.append(res.appendingPathComponent("Models")) }
        candidates.append(Store.folder.appendingPathComponent("Models"))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("vocab.txt").path) }
    }

    private func loadModel() {
        guard let folder = Self.modelFolder() else {
            modelStatus = "Lip-reading model not found. Reinstall SilentType."
            return
        }
        Task.detached(priority: .userInitiated) {
            do {
                let network = try CoreMLLipNetwork(folder: folder)
                let reader = LipReader(network: network, tokens: network.tokens)
                // Warm up so the first real dictation isn't slow.
                _ = try? reader.read(MouthClip(pixels: [Float](repeating: 0, count: 10 * 88 * 88), frameCount: 10))
                await MainActor.run {
                    self.reader = reader
                    self.modelReady = true
                    self.modelStatus = "Ready"
                }
            } catch {
                await MainActor.run { self.modelStatus = "Couldn't load the lip-reading model: \(error.localizedDescription)" }
            }
        }
    }

    // MARK: Flow

    private func begin() {
        guard phase == .idle || isFinished else { return }
        resetWork?.cancel()
        guard modelReady else { show(.problem("Still loading the lip-reading model. Try again in a moment.")); return }
        guard Permission.camera.isGranted else { show(.problem("SilentType needs camera access. Open Settings to grant it.")); return }
        do {
            try camera.start(deviceID: settings.cameraID)
        } catch {
            show(.problem(error.localizedDescription))
            return
        }
        clip.reset()
        mouth = nil
        faceVisible = false
        recording = true
        startedAt = Date()
        phase = .watching
    }

    private func cancel() {
        guard recording else { return }
        recording = false
        camera.stop()
        phase = .idle
    }

    private func finish() {
        guard recording else { return }
        recording = false
        camera.stop()
        let held = Date().timeIntervalSince(startedAt)
        guard held >= 0.4 else { phase = .idle; return }   // a tap, not a dictation
        guard clip.crops.count >= 8, let mouthClip = clip.build(), mouthClip.frameCount >= 8 else {
            show(.problem("I couldn't see your mouth. Face the camera in good light."))
            return
        }
        phase = .reading
        Self.saveDebugStrip(clip.crops)
        let reader = self.reader!
        let settings = self.settings
        let app = NSWorkspace.shared.frontmostApplication?.localizedName
        Task.detached(priority: .userInitiated) {
            let guesses = ((try? reader.read(mouthClip)) ?? []).map(\.text).filter { !$0.isEmpty }
            guard !guesses.isEmpty else {
                await self.show(.problem("I couldn't make out any words. Try moving your lips a little more."))
                return
            }
            await MainActor.run { self.phase = .polishing }
            let vocabulary = Vocabulary.load()
            let request = CleanupRequest(guesses: guesses, words: vocabulary.allTerms, appName: app)
            let cleaned = await Cleanup.run(request, settings: settings, claudeKey: Keychain.claudeKey)
            let text = vocabulary.apply(to: cleaned.text)
            await MainActor.run {
                self.lastEngine = cleaned.engine
                guard !text.isEmpty else { self.show(.problem("Nothing to type.")); return }
                Typer.type(text)
                if settings.saveHistory {
                    History.append(SilentKit.Dictation(guesses: guesses, text: text, engine: cleaned.engine, app: app))
                }
                self.show(.typed(text))
            }
        }
    }

    private var isFinished: Bool {
        if case .typed = phase { return true }
        if case .problem = phase { return true }
        return false
    }

    private func show(_ phase: Phase) {
        self.phase = phase
        let work = DispatchWorkItem { [weak self] in self?.phase = .idle }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (phase == .idle ? 0 : 2.5), execute: work)
    }

    private func receive(_ crop: MouthCrop?) {
        guard recording else { return }
        faceVisible = crop != nil
        guard let crop else { return }
        clip.add(crop)
        mouth = Self.image(crop)
    }

    /// When a file named `debug` exists in the data folder, saves the last dictation's mouth crops
    /// as one PNG strip (debug-last.png) so tracking problems can be seen.
    static func saveDebugStrip(_ crops: [MouthCrop]) {
        let folder = Store.folder
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("debug").path), !crops.isEmpty else { return }
        let side = MouthCrop.side, step = max(1, crops.count / 16)
        let picked = stride(from: 0, to: crops.count, by: step).prefix(16).map { crops[$0] }
        let width = side * picked.count
        var strip = [UInt8](repeating: 0, count: width * side)
        for (i, crop) in picked.enumerated() {
            for y in 0..<side { for x in 0..<side { strip[y * width + i * side + x] = crop.pixels[y * side + x] } }
        }
        guard let provider = CGDataProvider(data: Data(strip) as CFData),
              let image = CGImage(width: width, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: folder.appendingPathComponent("debug-last.png"))
    }

    static func image(_ crop: MouthCrop) -> CGImage? {
        let side = MouthCrop.side
        guard let provider = CGDataProvider(data: Data(crop.pixels) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
