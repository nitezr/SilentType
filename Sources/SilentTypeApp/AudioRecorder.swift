import AVFoundation

/// Records the microphone as 16 kHz mono floats, which is what the speech model wants.
/// Audio stays in memory only; it is never written to disk.
final class AudioRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    /// 0–1, for the level meter.
    private(set) var level: Float = 0

    func start(deviceUID: String? = nil) throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        AudioDevices.use(deviceUID, on: engine)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw RecorderError.noMicrophone }
        converter = AVAudioConverter(from: format, to: target)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in self?.append(buffer) }
        engine.prepare()
        try engine.start()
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
        while true {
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

    /// Stops and returns everything recorded.
    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // Let go of the microphone completely, so headphones return to full-quality audio.
        engine.reset()
        lock.lock(); defer { lock.unlock() }
        level = 0
        return samples
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
        lock.lock()
        samples.append(contentsOf: chunk)
        level = min(1, rms * 12)
        lock.unlock()
    }
}

enum RecorderError: LocalizedError {
    case noMicrophone, unreadable
    var errorDescription: String? { self == .noMicrophone ? "No microphone found." : "SilentType can't read that file. Try an audio file such as .m4a, .mp3 or .wav." }
}
