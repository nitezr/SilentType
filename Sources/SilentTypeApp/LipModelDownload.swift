import CoreML
import CryptoKit
import Foundation
import LipReader
import SilentKit

/// Fetches a lip reading model only when the user asks for it, checks it, and unpacks it
/// into SilentType's Models folder. Nothing here runs at install or first launch.
struct LipModelPackage: Sendable {
    let url: URL
    let sha256: String
    let sizeMB: Int
    /// What ends up in the Models folder. A `.mlmodelc` may be in the zip as an `.mlpackage`, which
    /// is compiled for this Mac.
    let items: [String]

    static let main = LipModelPackage(
        url: URL(string: "https://github.com/nitezr/SilentType/releases/download/lip-model-v1/SilentType-LipModel-v1.zip")!,
        sha256: "b6036bdd67b5170385567e1b15512692614f330cb37c87a044929f7ea5145509", sizeMB: 220,
        items: ["LipEncoder.mlmodelc", "LipDecoder.mlmodelc", "vocab.txt"])

    /// FLARE Large, the optional second reader.
    static let second = LipModelPackage(
        url: URL(string: "https://github.com/nitezr/SilentType/releases/download/lip-model-flare-v1/SilentType-FLARE-v1.zip")!,
        sha256: "a6043fbb46d1fe7db789fb8f0d2e75b401617d738787166a2c5f966363d21a44", sizeMB: 351, items: FlareNetwork.files)

    var installed: Bool {
        items.allSatisfy { FileManager.default.fileExists(atPath: Store.modelsFolder.appendingPathComponent($0).path) }
    }

    enum Failure: LocalizedError {
        case http(Int), checksum, unzip, space
        var errorDescription: String? {
            switch self {
            case .http(404): return "The model isn't published yet."
            case .http(let code): return "The server answered \(code)."
            case .checksum: return "The download was damaged. Try again."
            case .unzip: return "Couldn't unpack the model."
            case .space: return "Not enough free disk space."
            }
        }
    }

    /// Downloads, verifies and installs the model. `progress` gets 0...1.
    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        // Room for the zip, the unpacked files and the compiled copy.
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < Int64(sizeMB) * 4_000_000 { throw Failure.space }
        let relay = ModelFetch.ProgressRelay(progress, expectedBytes: Int64(sizeMB) * 1_000_000)
        let session = URLSession(configuration: .default, delegate: relay, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Failure.http(http.statusCode) }
        guard try ModelFetch.digest(of: file) == sha256 else { throw Failure.checksum }

        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("silenttype-lip-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging); try? fm.removeItem(at: file) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, staging.path]
        try unzip.run()
        unzip.waitUntilExit()
        for item in items where item.hasSuffix(".mlmodelc") {
            let package = staging.appendingPathComponent(item.replacingOccurrences(of: ".mlmodelc", with: ".mlpackage"))
            guard fm.fileExists(atPath: package.path) else { continue }
            let compiled = try await MLModel.compileModel(at: package)
            try fm.moveItem(at: compiled, to: staging.appendingPathComponent(item))
        }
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

    func remove() {
        for item in items { try? FileManager.default.removeItem(at: Store.modelsFolder.appendingPathComponent(item)) }
    }
}

/// Shared download helpers: progress reporting and SHA-256 checks.
enum ModelFetch {
    static func digest(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    final class ProgressRelay: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let report: @Sendable (Double) -> Void
        let expected: Int64
        init(_ report: @escaping @Sendable (Double) -> Void, expectedBytes: Int64) { self.report = report; expected = expectedBytes }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
            report(min(0.99, Double(written) / Double(total > 0 ? total : expected)))
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    /// Downloads one file, checks it and moves it into place.
    static func file(from url: URL, sha256: String, expectedBytes: Int64, to target: URL,
                     progress: @escaping @Sendable (Double) -> Void) async throws {
        let relay = ProgressRelay(progress, expectedBytes: expectedBytes)
        let session = URLSession(configuration: .default, delegate: relay, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw LipModelPackage.Failure.http(http.statusCode) }
        guard try digest(of: file) == sha256 else { throw LipModelPackage.Failure.checksum }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: file, to: target)
        progress(1)
    }
}
