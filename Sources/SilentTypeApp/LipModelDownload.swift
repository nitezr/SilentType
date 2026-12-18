import CryptoKit
import Foundation
import SilentKit

/// Fetches the lip reading model only when the user asks for it, checks it, and unpacks it
/// into SilentType's Models folder. Nothing here runs at install or first launch.
enum LipModelPackage {
    static let url = URL(string: "https://github.com/nitezr/SilentType/releases/download/lip-model-v1/SilentType-LipModel-v1.zip")!
    static let sha256 = "b6036bdd67b5170385567e1b15512692614f330cb37c87a044929f7ea5145509"
    static let sizeMB = 220
    static let items = ["LipEncoder.mlmodelc", "LipDecoder.mlmodelc", "vocab.txt"]

    enum Failure: LocalizedError {
        case http(Int), checksum, unzip
        var errorDescription: String? {
            switch self {
            case .http(404): return "The model isn't published yet."
            case .http(let code): return "The server answered \(code)."
            case .checksum: return "The download was damaged. Try again."
            case .unzip: return "Couldn't unpack the model."
            }
        }
    }

    /// Downloads, verifies and installs the model. `progress` gets 0...1.
    static func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        let relay = ProgressRelay(progress)
        let session = URLSession(configuration: .default, delegate: relay, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Failure.http(http.statusCode) }
        guard try digest(of: file) == sha256 else { throw Failure.checksum }

        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("silenttype-lip-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging); try? fm.removeItem(at: file) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, staging.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0,
              items.allSatisfy({ fm.fileExists(atPath: staging.appendingPathComponent($0).path) }) else { throw Failure.unzip }

        try fm.createDirectory(at: Store.modelsFolder, withIntermediateDirectories: true)
        for item in items {
            let target = Store.modelsFolder.appendingPathComponent(item)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: staging.appendingPathComponent(item), to: target)
        }
        progress(1)
    }

    static func remove() {
        for item in items { try? FileManager.default.removeItem(at: Store.modelsFolder.appendingPathComponent(item)) }
    }

    private static func digest(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private final class ProgressRelay: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let report: @Sendable (Double) -> Void
        init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
            let total = expected > 0 ? Double(expected) : Double(LipModelPackage.sizeMB) * 1_000_000
            report(min(0.99, Double(written) / total))
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}
