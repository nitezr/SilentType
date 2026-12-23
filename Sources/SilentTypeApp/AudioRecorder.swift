import AVFoundation
import QuartzCore

/// Records one microphone as 16 kHz mono floats, which is what the speech model wants.
/// Audio stays in memory only; it is never written to disk.
///
/// It records through AVCaptureSession bound to exactly the chosen mic. AVAudioEngine is not
/// used: its input node opens macOS's default input first, and when that is a Bluetooth
/// headset, just touching it switches the headphones into call mode (16 kHz mono), which
/// makes music sound flat until the headphones reconnect.
final class AudioRecorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var session: AVCaptureSession?
    private let queue = DispatchQueue(label: "silenttype.audio", qos: .userInteractive)
    /// When the first sound arrived, on the Mac's own clock, to line the sound up with the camera.
    private(set) var firstSound: Double?
    /// 0–1, for the level meter.
    private(set) var level: Float = 0
    /// Name of the mic in use, for Settings.
    private(set) var deviceName: String?

    func start(priority: [String]) throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); level = 0; firstSound = nil; lock.unlock()
        guard let mic = AudioDevices.pick(priority: priority),
              let device = AVCaptureDevice(uniqueID: mic.uid) ?? AVCaptureDevice.default(for: .audio) else {
            throw RecorderError.noMicrophone
        }
        let session = AVCaptureSession()
        session.beginConfiguration()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw RecorderError.noMicrophone }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw RecorderError.noMicrophone }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        self.session = session
        deviceName = device.localizedName
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                          dataPointerOut: &pointer) == kCMBlockBufferNoErr, let pointer else { return }
        let count = length / MemoryLayout<Float>.size
        let chunk = pointer.withMemoryRebound(to: Float.self, capacity: count) { Array(UnsafeBufferPointer(start: $0, count: count)) }
        let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
        let now = CACurrentMediaTime()
        lock.lock()
        if firstSound == nil { firstSound = now - Double(count) / 16_000 }
        samples.append(contentsOf: chunk)
        level = min(1, rms * 12)
        lock.unlock()
    }

    /// What has been recorded so far, without stopping (for the live preview).
    func snapshot() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    /// Reads an audio file as 16 kHz mono, for transcribing saved recordings.
    static func load(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32_768) else { throw RecorderError.unreadable }
        var out: [Float] = []
        // Reading past the end is an error, so stop there.
        while file.framePosition < file.length {
            try file.read(into: input)
            if input.frameLength == 0 { break }
            let capacity = AVAudioFrameCount(Double(input.frameLength) * 16_000 / file.processingFormat.sampleRate) + 64
            guard let buffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { break }
            var fed = false
            var error: NSError?
            converter.convert(to: buffer, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return input
            }
            if let data = buffer.floatChannelData?[0] { out.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))) }
        }
        return out
    }

    /// Stops, lets go of the mic, and returns everything recorded.
    func stop() -> [Float] {
        session?.stopRunning()
        session = nil
        lock.lock(); defer { lock.unlock() }
        level = 0
        return samples
    }
}

enum RecorderError: LocalizedError {
    case noMicrophone, unreadable
    var errorDescription: String? { self == .noMicrophone ? "No microphone found." : "SilentType can't read that file. Try an audio file such as .m4a, .mp3 or .wav." }
}
