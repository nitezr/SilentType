import AVFoundation
import CoreImage
import QuartzCore
import LipReader
import Vision

/// Live readings for the camera check: how big your face is, how bright it is, how centred.
struct CameraCheck: Equatable {
    var preview: CGImage?
    /// 0–1 each; 1 is ideal.
    var faceSize: Double = 0
    var light: Double = 0
    var centred: Double = 0
    var faceFound = false

    var hint: String {
        if !faceFound { return "Can't see a face. Look at the camera." }
        if faceSize < 0.6 { return "Move a little closer." }
        if faceSize > 1.4 { return "Move back a little." }
        if light < 0.5 { return "It's too dark. Add light in front of you." }
        if centred < 0.6 { return "Centre your face in the frame." }
        return "Looks great."
    }

    var allGood: Bool { faceFound && (0.6...1.4).contains(faceSize) && light >= 0.5 && centred >= 0.6 }
}

/// Runs the camera and turns each frame into a mouth crop. The camera only runs while you
/// dictate (or during the camera check), so the camera light tells you exactly when it's on.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Device: Identifiable, Hashable {
        let id: String
        let name: String
        let builtIn: Bool
    }

    /// Built-in camera first. iPhones (Continuity Camera) are listed but never picked by default.
    static func devices() -> [Device] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices
            .map { Device(id: $0.uniqueID, name: $0.localizedName, builtIn: $0.deviceType == .builtInWideAngleCamera) }
            .sorted { $0.builtIn && !$1.builtIn }
    }

    static func defaultDevice() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified)
            .devices.first
            ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices.first
            ?? AVCaptureDevice.default(for: .video)
    }

    /// Called on the camera queue with each new crop, or nil when no face is visible.
    var onCrop: ((MouthCrop?) -> Void)?
    /// When the first mouth of this recording was seen, on the Mac's own clock. nil until then.
    var firstMouth: Double? { timing.withLock { seen } }
    private let timing = NSLock()
    private var seen: Double?
    /// Called about 8 times a second while `checking` is on.
    var onCheck: ((CameraCheck) -> Void)?
    var checking = false
    /// Development aids: sees every frame, and can keep to widescreen to compare.
    var onBuffer: ((CVPixelBuffer) -> Void)?
    var widescreen = false

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "silenttype.camera", qos: .userInteractive)
    private let tracker = MouthTracker()
    private let context = CIContext()
    private var configuredID: String??
    private var lastCheck = 0.0
    private var device: AVCaptureDevice?
    /// The tall format to use instead of the 720p preset, if the camera has one.
    private var format: AVCaptureDevice.Format?

    var isRunning: Bool { session.isRunning }

    /// Finds and sets up the camera without turning it on, so the first dictation doesn't have to
    /// (that takes up to half a second, and the microphone would wait for it).
    func prepare(deviceID: String?) {
        queue.async { [self] in
            guard !session.isRunning, configuredID != .some(deviceID) || session.inputs.isEmpty else { return }
            try? configure(deviceID: deviceID)
        }
    }

    /// `face`: also keep a picture of the whole face, which only the second lip reader uses.
    func start(deviceID: String?, face: Bool = false) throws {
        try queue.sync {
            tracker.wantsFace = face
            if configuredID != .some(deviceID) || session.inputs.isEmpty { try configure(deviceID: deviceID) }
            tracker.reset()
            timing.withLock { seen = nil }
        }
        // Starting the session can take most of a second; don't hold up the key or the mic for it.
        queue.async { [self] in
            guard !session.isRunning else { return }
            // macOS goes back to the preset's format unless the device stays locked while it starts.
            let locked = format != nil && (try? device?.lockForConfiguration()) != nil
            if locked { useFormat() }
            session.startRunning()
            if locked { device?.unlockForConfiguration() }
        }
    }

    /// Call with the device locked.
    private func useFormat() {
        guard let device else { return }
        if let format, device.activeFormat != format { device.activeFormat = format }
        // Lip reading wants a steady 30 fps more than it wants resolution.
        if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 }) {
            let fps = CMTime(value: 1, timescale: 30)
            device.activeVideoMinFrameDuration = fps
            device.activeVideoMaxFrameDuration = fps
        }
    }

    /// The most nearly square size, as an index into `sizes`. Widescreen video leaves out the top and
    /// bottom of what many cameras see, so a tilted laptop screen soon puts your chin out of the picture.
    /// nil when nothing is taller than widescreen; upright phone video is too narrow to use.
    static func tallest(_ sizes: [(width: Int, height: Int)]) -> Int? {
        sizes.indices.filter { sizes[$0].height >= 1000 && sizes[$0].height <= sizes[$0].width && sizes[$0].height * 16 > sizes[$0].width * 10 }
            .max { a, b in
                let (p, q) = (sizes[a], sizes[b])
                let (l, r) = (p.height * q.width, q.height * p.width)
                return l == r ? p.width > q.width : l < r
            }
    }

    func stop() {
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    private func configure(deviceID: String?) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)

        guard let device = deviceID.flatMap(AVCaptureDevice.init(uniqueID:)) ?? Self.defaultDevice() else {
            throw CameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.busy }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        self.device = device
        let steady = device.formats.filter { $0.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 } }
        let sizes = steady.map { let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription); return (width: Int(d.width), height: Int(d.height)) }
        let tall = widescreen ? nil : Self.tallest(sizes)
        format = tall.map { steady[$0] }

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        var video: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        if let size = tall.map({ sizes[$0] }) {
            // As many pixels as 720p has, so finding the face takes no longer.
            let shrink = min(1, (1280.0 * 720 / Double(size.width * size.height)).squareRoot())
            video[kCVPixelBufferWidthKey as String] = Int(Double(size.width) * shrink / 2) * 2
            video[kCVPixelBufferHeightKey as String] = Int(Double(size.height) * shrink / 2) * 2
        }
        output.videoSettings = video
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CameraError.busy }
        session.addOutput(output)

        if (try? device.lockForConfiguration()) != nil {
            useFormat()
            device.unlockForConfiguration()
        }
        configuredID = .some(deviceID)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if checking {
            if time - lastCheck >= 0.12 { lastCheck = time; onCheck?(check(buffer)) }
            return
        }
        onBuffer?(buffer)
        let arrived = CACurrentMediaTime()
        let crop = tracker.crop(buffer, time: time)
        if crop != nil { timing.withLock { if seen == nil { seen = arrived } } }
        onCrop?(crop)
    }

    private func check(_ buffer: CVPixelBuffer) -> CameraCheck {
        var result = CameraCheck()
        let image = CIImage(cvPixelBuffer: buffer)
        let scale = 480 / image.extent.width
        let small = image.transformed(by: CGAffineTransform(scaleX: -scale, y: scale)) // mirror, like a mirror
        let shifted = small.transformed(by: CGAffineTransform(translationX: -small.extent.minX, y: -small.extent.minY))
        result.preview = context.createCGImage(shifted, from: shifted.extent)

        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return result }
        result.faceFound = true
        let box = face.boundingBox
        // Ideal: face about a quarter of the frame width.
        result.faceSize = Double(box.width / 0.25)
        let dx = abs(box.midX - 0.5), dy = abs(box.midY - 0.5)
        result.centred = max(0, 1 - Double(max(dx, dy)) * 2.5)
        // Brightness of the face area.
        let w = image.extent.width, h = image.extent.height
        let faceRect = CGRect(x: box.minX * w, y: box.minY * h, width: box.width * w, height: box.height * h)
        if let avg = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: faceRect)])?.outputImage {
            var px = [UInt8](repeating: 0, count: 4)
            context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            let luma = (0.299 * Double(px[0]) + 0.587 * Double(px[1]) + 0.114 * Double(px[2])) / 255
            result.light = min(1, luma / 0.4)
        }
        return result
    }
}

enum CameraError: LocalizedError {
    case noCamera, busy

    var errorDescription: String? {
        switch self {
        case .noCamera: return "No camera found."
        case .busy: return "The camera is in use by another app."
        }
    }
}
