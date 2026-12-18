import AVFoundation
import CoreImage
import LipReader

/// Runs the webcam and turns each frame into a mouth crop. The camera only runs while you hold
/// the dictation key, so the green camera light is your signal that SilentType is watching.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Device: Identifiable, Hashable {
        let id: String
        let name: String
    }

    static func devices() -> [Device] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Called on the camera queue with each new crop, or nil when no face is visible.
    var onCrop: ((MouthCrop?) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "silenttype.camera", qos: .userInteractive)
    private let tracker = MouthTracker()
    private var configuredID: String??

    func start(deviceID: String?) throws {
        try queue.sync {
            if configuredID != .some(deviceID) || session.inputs.isEmpty { try configure(deviceID: deviceID) }
            tracker.reset()
            if !session.isRunning { session.startRunning() }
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

        let device = deviceID.flatMap(AVCaptureDevice.init(uniqueID:))
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video)
        guard let device else { throw CameraError.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.busy }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CameraError.busy }
        session.addOutput(output)

        // Lip reading wants a steady 30 fps more than it wants resolution.
        if (try? device.lockForConfiguration()) != nil {
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 }) {
                let fps = CMTime(value: 1, timescale: 30)
                device.activeVideoMinFrameDuration = fps
                device.activeVideoMaxFrameDuration = fps
            }
            device.unlockForConfiguration()
        }
        configuredID = .some(deviceID)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        onCrop?(tracker.crop(buffer, time: time))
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
