import Foundation

/// macOS saves a prepared copy of every Core ML model an app loads, in the app's Caches folder. It
/// makes another whenever a model changes or moves, and never removes the old ones. A tuned lip
/// model is about 390 MB a copy, so daily tuning would slowly fill the disk.
public enum ModelCache {
    /// The models in use need well under this. More means old copies have piled up.
    public static let limit = 3_000_000_000

    /// Where macOS keeps this app's copies.
    public static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName, isDirectory: true)
            .appendingPathComponent("com.apple.e5rt.e5bundlecache", isDirectory: true)
    }

    /// Removes every copy when they've grown past `limit`. Call it before any model is loaded. macOS
    /// makes the ones it needs again, so the first load after this takes a little longer.
    @discardableResult
    public static func clearIfLarge(_ folder: URL = folder, limit: Int = limit) -> Bool {
        guard size(folder) > limit else { return false }
        return (try? FileManager.default.removeItem(at: folder)) != nil
    }

    /// The copies there are now, one folder each: `<macOS build>/<model>`.
    public static func copies(_ folder: URL = folder) -> Set<String> {
        let files = FileManager.default
        let builds = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(builds.flatMap { build in
            ((try? files.contentsOfDirectory(atPath: folder.appendingPathComponent(build).path)) ?? []).map { "\(build)/\($0)" }
        })
    }

    /// Removes copies made for a model that was only needed for a moment.
    public static func remove(_ copies: Set<String>, from folder: URL = folder) {
        for copy in copies { try? FileManager.default.removeItem(at: folder.appendingPathComponent(copy)) }
    }

    static func size(_ folder: URL) -> Int {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        var total = 0
        for case let file as URL in all {
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true else { continue }
            total += info.fileSize ?? 0
        }
        return total
    }
}
