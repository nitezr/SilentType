import CoreImage
import CoreVideo
import Foundation
import Vision

/// One camera frame turned into a level, scaled 96×96 grey picture of the mouth.
public struct MouthCrop: Sendable {
    public static let side = 96
    public let time: Double          // seconds, from the camera clock
    public let pixels: [UInt8]       // row-major, top row first
    /// The whole face at the same size, unturned. Only kept when the second reader needs it.
    public let face: [UInt8]?
    /// How open the mouth is (lip gap over mouth width), for the live meter.
    public let openness: Float
    /// The face around the mouth, for the live picture. The lip models never see it.
    public let preview: [UInt8]?
    /// Set when the camera's picture ends before the mouth crop does, so part of it is missing.
    public let cutOff: CutOff?

    public enum CutOff: Sendable { case bottom, elsewhere }

    public init(time: Double, pixels: [UInt8], face: [UInt8]? = nil, openness: Float, preview: [UInt8]? = nil, cutOff: CutOff? = nil) {
        self.time = time
        self.pixels = pixels
        self.face = face
        self.openness = openness
        self.preview = preview
        self.cutOff = cutOff
    }
}

/// Finds the face in each frame, then cuts out the mouth the way the lip model was trained to see
/// it: eyes level, a fixed face size, the mouth in the middle.
public final class MouthTracker: @unchecked Sendable {
    /// Distance between the eye centres, in pixels, in the crop. Auto-AVSR's training crops are cut
    /// from faces warped onto its 68-point mean face, where the eye centres are 54.3 pixels apart.
    static let eyeDistance: CGFloat = 54.3
    /// Smoothing for position, size and angle, so the crop doesn't jitter between frames.
    static let smoothing: CGFloat = 0.35

    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private var center: CGPoint?
    private var scale: CGFloat = 1
    private var angle: CGFloat = 0
    private var faceBox: (x: CGFloat, y: CGFloat, side: CGFloat)?
    /// Also keep the whole face with each crop, for the second reader.
    public var wantsFace = false

    public init() {}

    public func reset() {
        center = nil
        faceBox = nil
    }

    /// nil when there's no face in the frame.
    public func crop(_ buffer: CVPixelBuffer, time: Double) -> MouthCrop? {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let landmarks = face.landmarks,
              let leftEye = landmarks.leftEye, let rightEye = landmarks.rightEye,
              let lips = landmarks.outerLips else { return nil }

        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        // Order the eyes by position in the image, not by Vision's naming, so the crop can never
        // end up upside down.
        let a = Self.mean(leftEye.pointsInImage(imageSize: size))
        let b = Self.mean(rightEye.pointsInImage(imageSize: size))
        let (l, r) = a.x <= b.x ? (a, b) : (b, a)
        let lipPoints = lips.pointsInImage(imageSize: size)
        let mouth = Self.mean(lipPoints)
        let eyes = hypot(r.x - l.x, r.y - l.y)
        guard eyes > 4 else { return nil }

        // Vision's image points have the origin at the bottom left, like Core Image.
        let targetScale = Self.eyeDistance / eyes
        let targetAngle = atan2(r.y - l.y, r.x - l.x)
        if let c = center {
            let k = Self.smoothing
            center = CGPoint(x: c.x + (mouth.x - c.x) * k, y: c.y + (mouth.y - c.y) * k)
            scale += (targetScale - scale) * k
            angle += (targetAngle - angle) * k
        } else {
            center = mouth
            scale = targetScale
            angle = targetAngle
        }
        guard let c = center else { return nil }

        // Beyond the camera's edge the crop is black. Repeating the edge there looks nicer but reads worse:
        // with the bottom 30 rows of 90 clips missing, 28% of words right against 36% for black.
        let half = CGFloat(MouthCrop.side) / 2
        let transform = CGAffineTransform(translationX: -c.x, y: -c.y)
            .concatenating(CGAffineTransform(rotationAngle: -angle))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: half, y: half))
        let image = CIImage(cvPixelBuffer: buffer)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .transformed(by: transform, highQualityDownsample: true)

        let whole = render(faceImage(buffer, eyes: Self.mean([l, r]), mouth: mouth, apart: eyes))
        return MouthCrop(time: time, pixels: render(image), face: wantsFace ? whole : nil, openness: Self.openness(lipPoints),
                         preview: whole, cutOff: Self.cutOff(center: c, reach: half / scale, frame: size))
    }

    /// Whether more than 15% of a square crop lies past an edge of the frame (origin bottom left).
    /// Below the mouth that means the chin is gone and the lips are next.
    static func cutOff(center: CGPoint, reach: CGFloat, frame: CGSize) -> MouthCrop.CutOff? {
        let allowed = 0.15 * 2 * reach
        if reach - center.y > allowed { return .bottom }
        if reach - center.x > allowed || center.x + reach - frame.width > allowed || center.y + reach - frame.height > allowed { return .elsewhere }
        return nil
    }

    private func render(_ image: CIImage) -> [UInt8] {
        let side = MouthCrop.side
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { ptr in
            context.render(image, toBitmap: ptr.baseAddress!, rowBytes: side,
                           bounds: CGRect(x: 0, y: 0, width: side, height: side),
                           format: .L8, colorSpace: nil)
        }
        return pixels
    }

    /// A square around the face, framed like FLARE's training video: centred halfway between the eyes
    /// and the mouth, and 1.6 times as wide as the face. The face's size comes from the eyes and mouth,
    /// measured against full face landmarks on the 238 clips the second reader was chosen on.
    private func faceImage(_ buffer: CVPixelBuffer, eyes: CGPoint, mouth: CGPoint, apart: CGFloat) -> CIImage {
        let target = (x: eyes.x + 0.49 * (mouth.x - eyes.x), y: eyes.y + 0.49 * (mouth.y - eyes.y),
                      side: 1.6 * 1.317 * (hypot(mouth.x - eyes.x, mouth.y - eyes.y) + apart))
        let k = Self.smoothing
        let box = faceBox.map { (x: $0.x + (target.x - $0.x) * k, y: $0.y + (target.y - $0.y) * k,
                                 side: $0.side + (target.side - $0.side) * k) } ?? target
        faceBox = box
        let scale = CGFloat(MouthCrop.side) / box.side, half = CGFloat(MouthCrop.side) / 2
        // Beyond the camera's edge, repeat the edge instead of showing black.
        return CIImage(cvPixelBuffer: buffer)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -box.x, y: -box.y)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: half, y: half)), highQualityDownsample: true)
    }

    static func mean(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    static func openness(_ points: [CGPoint]) -> Float {
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max(), maxX > minX else { return 0 }
        return Float((maxY - minY) / (maxX - minX))
    }
}

/// Collects mouth crops while the key is held and turns them into a 25 fps clip for the model.
public struct ClipBuilder: Sendable {
    /// The lip model's input normalisation (Auto-AVSR's training statistics).
    static let mean: Float = 0.421
    static let std: Float = 0.165

    public private(set) var crops: [MouthCrop] = []
    public init() {}

    public mutating func add(_ crop: MouthCrop) { crops.append(crop) }
    public mutating func reset() { crops.removeAll() }

    public var duration: Double {
        guard let first = crops.first, let last = crops.last else { return 0 }
        return last.time - first.time
    }

    /// False when the lips stayed about as open the whole time, so nothing was mouthed. Compares the
    /// 10th and 90th percentile, so one badly tracked frame doesn't count as movement.
    public var mouthMoved: Bool {
        let open = crops.map(\.openness).sorted()
        guard open.count >= 8 else { return false }
        return open[open.count * 9 / 10] - open[open.count / 10] > 0.05
    }

    /// The crop nearest to each frame of a 25 fps video.
    private func resampled() -> [MouthCrop] {
        guard let first = crops.first, crops.count >= 2 else { return [] }
        var j = 0
        return (0...Int((duration * MouthClip.framesPerSecond).rounded())).map { i in
            let t = first.time + Double(i) / MouthClip.framesPerSecond
            while j + 1 < crops.count && abs(crops[j + 1].time - t) <= abs(crops[j].time - t) { j += 1 }
            return crops[j]
        }
    }

    /// The full 96×96 crops resampled to 25 fps, as stored for learning. `face` is nil unless every
    /// frame has one.
    public func resampledFrames() -> (pixels: [UInt8], face: [UInt8]?, count: Int)? {
        let frames = resampled()
        guard !frames.isEmpty else { return nil }
        let faces = frames.compactMap(\.face)
        return (frames.flatMap(\.pixels), faces.count == frames.count ? faces.flatMap { $0 } : nil, frames.count)
    }

    /// Turns stored 96×96 frames (25 fps) back into lip-model input. `view` 0 is what the reader sees;
    /// others shift the crop a few pixels and mirror every second one, as extra pictures to learn from.
    public static func clip(fromStored frames: [UInt8], face: [UInt8]? = nil, count: Int, view: Int = 0) -> MouthClip? {
        let shifts = [(0, 0), (-3, 2), (3, -2), (2, 3), (-2, -3), (4, 0), (0, -4), (-4, 1)]
        let shift = shifts[view % shifts.count], mirrored = view % 2 == 1
        guard count > 0, let mouth = input(frames, count: count, shift: shift, mirrored: mirrored) else { return nil }
        return MouthClip(pixels: mouth, face: face.flatMap { input($0, count: count, shift: shift, mirrored: mirrored) }, frameCount: count)
    }

    /// Centre-crops 96×96 frames to 88×88 and normalises them. It also flips them left-right: the
    /// Mac's camera gives a mirror image, and the models were trained on unmirrored video (reading
    /// your saved clips: 31% mirrored, 35% unmirrored).
    private static func input(_ frames: [UInt8], count: Int, shift: (Int, Int), mirrored: Bool) -> [Float]? {
        let full = MouthCrop.side, side = MouthClip.side, middle = (full - side) / 2
        guard frames.count == count * full * full else { return nil }
        let left = middle + shift.0, topRow = middle + shift.1
        var pixels = [Float](repeating: 0, count: count * side * side)
        for i in 0..<count {
            let src = i * full * full, dst = i * side * side
            for y in 0..<side {
                let row = src + (y + topRow) * full + left
                for x in 0..<side { pixels[dst + y * side + x] = (Float(frames[row + (mirrored ? x : side - 1 - x)]) / 255 - mean) / std }
            }
        }
        return pixels
    }

    /// The clip as the readers see it.
    public func build() -> MouthClip? {
        resampledFrames().flatMap { Self.clip(fromStored: $0.pixels, face: $0.face, count: $0.count) }
    }
}
