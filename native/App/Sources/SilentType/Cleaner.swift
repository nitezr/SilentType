import Foundation
import SilentTypeAppCore
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns the lip reader's n-best list into the sentence that gets pasted. Runs on the model queue.
///
/// 1. Apple Intelligence (macOS 26, on device) with the small prompt, kept to the lip reader's own
///    words (`within_guesses`, at most one word changed), as the Python app does for small models.
/// 2. Claude, when you saved an API key: raw HTTPS, 10 s timeout.
/// 3. Ollama, a local server on this Mac, when you pick it (Settings → Cleanup → Ollama).
/// 4. The offline rules (`basic_cleanup`): always the fallback, so a dictation is never lost.
final class Cleaner: @unchecked Sendable {
    struct Output {
        let text: String
        /// For history.jsonl, e.g. "claude (claude-haiku-5-5)" or "basic".
        let backend: String
    }

    static func backend(for choice: CleanupChoice) -> CleanupBackend {
        CleanupBackend.resolve(choice, appleAvailable: AppleCleanup.isAvailable, hasClaudeKey: ClaudeKey.isSet,
                               ollamaUp: choice == .ollama && OllamaClient.isUp)
    }

    /// For the menu: "Automatic · Apple Intelligence".
    static func summary(for choice: CleanupChoice) -> String {
        let resolved = Cleaner.backend(for: choice)
        switch choice {
        case .automatic: return "Automatic · \(resolved.title)"
        case .off: return "Off · basic rules"
        case .apple, .claude, .ollama:
            return resolved == .basic ? "\(choice.title) unavailable · basic rules" : choice.title
        }
    }

    /// When a dictation starts, the cleanup (the last step before the paste) gets ready while you
    /// talk instead of after you let go: Apple's model loads and reads its instructions, or the
    /// connection to Claude is opened.
    static func prepareForNextClean() {
        switch backend(for: Prefs.cleanup) {
        case .apple: AppleCleanup.prepare(instructions: Prompts.smallInstructions)
        case .claude: ClaudeClient.warmUp()
        case .ollama: OllamaClient.warmUp(model: Prefs.ollamaModel)
        case .basic: break
        }
    }

    func clean(_ raw: [String], context: String) -> Output {
        let contents = Storage.wordsFile()
        let words = Vocab.parse(contents), fixes = Vocab.parseFixes(contents)
        let candidates = TextRules.prepare(raw.map { Vocab.apply($0, terms: words, fixes: fixes) }, words: words)
        guard let top = candidates.first else { return Output(text: "", backend: "none") }
        var text: String?
        var used = "basic"
        switch Cleaner.backend(for: Prefs.cleanup) {
        case .apple:
            text = apple(candidates, words: words)
            used = "apple (on-device)"
        case .claude:
            text = claude(candidates, context: context, words: words)
            used = "claude (\(ClaudeAPI.model))"
        case .ollama:
            let model = Prefs.ollamaModel
            text = ollama(candidates, context: context, words: words, model: model)
            used = "ollama (\(model))"
        case .basic:
            break
        }
        if text == nil { used = "basic" }
        let chosen = (text ?? TextRules.basicCleanup(top)).trimmingCharacters(in: .whitespacesAndNewlines)
        let fixed = Vocab.apply(chosen, terms: words, fixes: fixes)
        return Output(text: Vocab.applyCase(fixed, words: words), backend: used)
    }

    private func apple(_ candidates: [String], words: [String]) -> String? {
        let instructions = Prompts.smallInstructions
        let prompt = Prompts.smallUser(candidates: candidates, words: words)
        guard let reply = waitFor(timeout: 8, { await AppleCleanup.respond(instructions: instructions, prompt: prompt) })
        else { return nil }
        let out = TextRules.firstLine(of: reply)
        // A small model that invents words is worse than no model (measured on real dictations).
        guard !out.isEmpty, !TextRules.isAllUpper(out),
              TextRules.withinGuesses(out, candidates: candidates, strict: false, maxEdits: 1) else {
            Log.cleanup.info("apple: reply rejected, using basic rules")
            return nil
        }
        return TextRules.fixCase(out)
    }

    private func claude(_ candidates: [String], context: String, words: [String]) -> String? {
        guard let key = ClaudeKey.current else { return nil }
        let prompt = Prompts.user(candidates: candidates, context: context, words: words)
        return waitFor(timeout: ClaudeAPI.timeout + 1) {
            await ClaudeClient.complete(system: Prompts.system, prompt: prompt, apiKey: key)
        }
    }
}

extension Cleaner {
    /// The small prompt (lowercase guesses, worked examples), as Apple's model gets. With the full
    /// prompt and ALL-CAPS guesses, qwen3:4b-instruct copies the caps and fixes nothing; with this
    /// one it fixes "can you tend me the neck" → "Can you send me the deck?" in about 0.3 s (M-series Air).
    fileprivate func ollama(_ candidates: [String], context: String, words: [String], model: String) -> String? {
        let prompt = Prompts.smallUser(candidates: candidates, words: words)
        guard let reply = waitFor(timeout: OllamaAPI.timeout + 1, {
            await OllamaClient.complete(model: model, system: Prompts.smallInstructions, prompt: prompt)
        }) else { return nil }
        let out = TextRules.firstLine(of: reply)
        // A sentence, not an answer or an essay: at most twice the guess's length plus a few words.
        let guessWords = candidates.first.map(Usage.wordCount) ?? 0
        guard !out.isEmpty, !TextRules.isAllUpper(out), Usage.wordCount(out) <= guessWords * 2 + 4 else {
            Log.cleanup.info("ollama: reply rejected, using basic rules")
            return nil
        }
        return TextRules.fixCase(out)
    }
}

/// A local Ollama server (https://ollama.com). Only text is sent, to 127.0.0.1.
enum OllamaClient {
    private static let lock = NSLock()
    private static var lastCheck: (at: Date, up: Bool)?

    /// Whether the server answers, checked at most every 10 s (a 0.4 s request) so the menu and
    /// each dictation don't wait on it.
    static var isUp: Bool {
        lock.lock()
        if let last = lastCheck, Date().timeIntervalSince(last.at) < 10 {
            lock.unlock()
            return last.up
        }
        lock.unlock()
        let up = ping()
        lock.lock()
        lastCheck = (Date(), up)
        lock.unlock()
        return up
    }

    private static func ping() -> Bool {
        let request = URLRequest(url: OllamaAPI.tagsEndpoint, timeoutInterval: 0.4)
        final class Result: @unchecked Sendable { var ok = false }
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            result.ok = (response as? HTTPURLResponse)?.statusCode == 200
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 0.6)
        return result.ok
    }

    /// The installed models, for Settings (empty when the server isn't running).
    static func models() async -> [String] {
        let request = URLRequest(url: OllamaAPI.tagsEndpoint, timeoutInterval: 1)
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return [] }
        return OllamaAPI.modelNames(fromTags: data)
    }

    /// Loads the model while you mouth, so the first cleanup doesn't wait for it.
    static func warmUp(model: String) {
        var request = URLRequest(url: OllamaAPI.generateEndpoint, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = OllamaAPI.warmUpBody(model: model)
        URLSession.shared.dataTask(with: request).resume()
    }

    static func complete(model: String, system: String, prompt: String) async -> String? {
        var request = URLRequest(url: OllamaAPI.chatEndpoint, timeoutInterval: OllamaAPI.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = OllamaAPI.body(model: model, system: system, prompt: prompt)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                Log.cleanup.error("ollama: HTTP \(http.statusCode, privacy: .public)")
                return nil
            }
            return OllamaAPI.text(fromResponse: data)
        } catch {
            Log.cleanup.error("ollama: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

enum ClaudeClient {
    /// Opens the HTTPS connection (or keeps it open) so the request after you let go skips DNS,
    /// TCP and TLS: roughly 0.1 s on a home network after a pause, more on a slow one. URLSession
    /// reuses the connection for `complete`. A HEAD without the key: nothing is sent or billed,
    /// and the "405 Method Not Allowed" it gets back is expected.
    static func warmUp() {
        var request = URLRequest(url: ClaudeAPI.endpoint, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: request) { _, _, _ in }.resume()
    }

    /// `POST /v1/messages`; nil on any error, refusal or timeout (the caller falls back to the rules).
    static func complete(system: String, prompt: String, apiKey: String) async -> String? {
        var request = URLRequest(url: ClaudeAPI.endpoint, timeoutInterval: ClaudeAPI.timeout)
        request.httpMethod = "POST"
        for (field, value) in ClaudeAPI.headers(apiKey: apiKey) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.httpBody = ClaudeAPI.body(system: system, prompt: prompt)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            guard (200..<300).contains(http.statusCode) else {
                let detail = String(data: data.prefix(300), encoding: .utf8) ?? ""
                Log.cleanup.error("claude: HTTP \(http.statusCode, privacy: .public) \(detail, privacy: .public)")
                return nil
            }
            return ClaudeAPI.text(fromResponse: data)
        } catch {
            Log.cleanup.error("claude: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

/// Apple's on-device model (Foundation Models framework, macOS 26 with Apple Intelligence on).
enum AppleCleanup {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return AppleModel.isAvailable
        }
        #endif
        return false
    }

    static func respond(instructions: String, prompt: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return await AppleModel.respond(instructions: instructions, prompt: prompt)
        }
        #endif
        return nil
    }

    static func prepare(instructions: String) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            AppleModel.prepare(instructions: instructions)
        }
        #endif
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
enum AppleModel {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// A session made at the start of the dictation, already prewarmed, with the instructions it
    /// was made with. Used once: each cleanup starts from a fresh transcript, as before.
    private static let prepared = Locked<(instructions: String, session: LanguageModelSession)?>(nil)

    static func prepare(instructions: String) {
        let session = LanguageModelSession(instructions: instructions)
        session.prewarm()  // loads the model and processes the instructions in the background
        prepared.set((instructions, session))
    }

    static func respond(instructions: String, prompt: String) async -> String? {
        do {
            // VERIFY: LanguageModelSession(instructions: String) and GenerationOptions(temperature:)
            // as named in the shipping macOS 26 SDK.
            let ready = prepared.mutate { value -> LanguageModelSession? in
                defer { value = nil }
                return value?.instructions == instructions ? value?.session : nil
            }
            let session = ready ?? LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0))
            return response.content
        } catch {
            Log.cleanup.error("apple: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
#endif

/// The Claude API key, in the login Keychain (never in UserDefaults or a file).
enum ClaudeKey {
    private static let account = "anthropic-api-key"
    /// nil: not looked up yet. Avoids a Keychain read for every menu redraw.
    private static let cache = Locked<String??>(nil)

    static var current: String? {
        if let cached = cache.get() { return cached }
        let value = Keychain.read(account: account)
        cache.set(.some(value))
        return value
    }

    static var isSet: Bool { current != nil }

    @discardableResult
    static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ok = Keychain.write(trimmed, account: account)
        cache.set(nil)
        return ok
    }

    static func remove() {
        Keychain.delete(account: account)
        cache.set(.some(nil))
    }
}

enum Keychain {
    private static let service = "com.nitezr.silenttype"

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func read(account: String) -> String? {
        var q = query(account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    static func write(_ value: String, account: String) -> Bool {
        let data = Data(value.utf8)
        let status = SecItemUpdate(query(account: account) as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else {
            Log.app.error("keychain update: \(status, privacy: .public)")
            return false
        }
        var add = query(account: account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrLabel as String] = "SilentType: Claude API key"
        let added = SecItemAdd(add as CFDictionary, nil)
        if added != errSecSuccess { Log.app.error("keychain add: \(added, privacy: .public)") }
        return added == errSecSuccess
    }

    static func delete(account: String) {
        SecItemDelete(query(account: account) as CFDictionary)
    }
}
