import Foundation

/// Downloads a model into the user's local Ollama, only when they click Download.
/// Talks to Ollama's own HTTP API on this Mac (`POST /api/pull`), so no Terminal is needed.
public enum OllamaPull {
    public enum Failure: Error, LocalizedError {
        case notLocal, notRunning, server(String)
        public var errorDescription: String? {
            switch self {
            case .notLocal: return "Ollama is set to another computer. SilentType only uses Ollama on this Mac."
            case .notRunning: return "Ollama isn't running. Open Ollama, or install it from ollama.com."
            case .server(let s): return s
            }
        }
    }

    public struct Progress: Equatable, Sendable {
        public var status: String
        public var fraction: Double?
        public init(status: String, fraction: Double?) { self.status = status; self.fraction = fraction }
    }

    /// Ollama's model name for S1-mini, without the `ollama pull` prefix.
    public static var s1Model: String { S1Mini.pullCommand.replacingOccurrences(of: "ollama pull ", with: "") }

    public static func pull(_ model: String, settings: Settings,
                            onProgress: @escaping @Sendable (Progress) -> Void) async throws {
        guard let base = settings.localOllamaURL.flatMap(URL.init(string:)) else { throw Failure.notLocal }
        var req = URLRequest(url: base.appendingPathComponent("api/pull"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
        req.timeoutInterval = 3600

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do { (bytes, response) = try await URLSession.shared.bytes(for: req) }
        catch { throw Failure.notRunning }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure.server("Ollama refused the download.")
        }
        for try await line in bytes.lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let err = obj["error"] as? String { throw Failure.server(err) }
            let status = obj["status"] as? String ?? ""
            var fraction: Double?
            if let total = (obj["total"] as? NSNumber)?.doubleValue, total > 0,
               let done = (obj["completed"] as? NSNumber)?.doubleValue {
                fraction = min(1, done / total)
            }
            onProgress(Progress(status: status, fraction: fraction))
            if status == "success" { return }
        }
    }
}
