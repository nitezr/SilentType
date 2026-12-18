import FluidAudio
import Foundation
import SilentKit
import SwiftUI

/// Downloads voice models on request, with progress, and says which are already on this Mac.
@MainActor
final class VoiceDownloads: ObservableObject {
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var failures: [String: String] = [:]
    @Published private(set) var installed: Set<String> = []

    nonisolated static func version(for id: String) -> AsrModelVersion? {
        switch id {
        case "parakeet-tdt-v2": return .v2
        case "parakeet-tdt-v3": return .v3
        case "parakeet-ultra": return .ultra
        default: return nil
        }
    }

    init() { refresh() }

    func refresh() {
        var found: Set<String> = ["apple-speech"]   // built into macOS
        if NemotronModel.isOnThisMac { found.insert(NemotronModel.id) }
        for m in ModelCatalog.voice {
            guard let v = Self.version(for: m.id) else { continue }
            if AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: v), version: v) { found.insert(m.id) }
        }
        installed = found
    }

    /// Deletes the downloaded files for a voice model.
    func remove(_ id: String) {
        guard let v = Self.version(for: id) else { return }
        try? FileManager.default.removeItem(at: AsrModels.defaultCacheDirectory(for: v))
        refresh()
    }

    func download(_ id: String) {
        guard let v = Self.version(for: id), progress[id] == nil else { return }
        failures[id] = nil
        progress[id] = 0
        Task {
            do {
                _ = try await AsrModels.download(version: v, progressHandler: { [weak self] p in
                    Task { @MainActor in
                        guard let self, self.progress[id] != nil else { return }
                        self.progress[id] = max(self.progress[id] ?? 0, p.fractionCompleted)
                    }
                })
                progress[id] = nil
                refresh()
            } catch {
                progress[id] = nil
                failures[id] = error.localizedDescription
            }
        }
    }
}
