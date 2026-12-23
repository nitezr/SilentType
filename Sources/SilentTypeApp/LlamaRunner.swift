import AppKit
import llama
import SilentKit

/// Runs small GGUF language models (like S1-mini) inside SilentType with llama.cpp on the GPU.
/// No Ollama, no server, nothing leaves this Mac. The model stays loaded for a few minutes
/// after use so the next dictation is instant, then it is released to free memory.
actor LlamaRunner {
    static let shared = LlamaRunner()

    enum Failure: LocalizedError {
        case load, context, tokenize, decode, quitting
        var errorDescription: String? {
            switch self {
            case .load: return "Couldn't load the model file."
            case .context: return "Couldn't start the model."
            case .tokenize: return "Couldn't read the text."
            case .decode: return "The model stopped unexpectedly."
            case .quitting: return "SilentType is quitting."
            }
        }
    }

    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loadedPath: String?
    private var lastUse = Date()
    private static var backendReady = false

    /// Whether a model was ever loaded and whether the app is quitting, readable without waiting
    /// for the actor, which may be busy generating.
    private final class Exit: @unchecked Sendable {
        private let lock = NSLock()
        private var loaded = false
        private var quitting = false

        var isQuitting: Bool { lock.withLock { quitting } }

        /// False when the app is quitting, so nothing should be loaded any more.
        func allowLoad() -> Bool {
            lock.withLock {
                if !quitting { loaded = true }
                return !quitting
            }
        }

        /// Stops new loads. Returns true if there may be a model to free.
        func begin() -> Bool {
            lock.withLock { quitting = true; return loaded }
        }
    }

    private nonisolated let exit = Exit()

    /// The answer to `applicationShouldTerminate`. llama.cpp aborts the whole app if it exits while
    /// a model is still loaded on the GPU, so stop any cleanup and free the model first.
    @MainActor static func quit() -> NSApplication.TerminateReply {
        guard shared.exit.begin() else { return .terminateNow }
        Task.detached(priority: .userInitiated) {
            await shared.unload()
            allowQuit()
        }
        return .terminateLater
    }

    /// While it waits for this reply, AppKit runs the main run loop inside `terminate`. If that was
    /// called from a main-actor task, no other one can start until it returns, so a task here would
    /// wait forever. A run loop block still gets its turn.
    private nonisolated static func allowQuit() {
        let loop = CFRunLoopGetMain()
        let modes = [CFRunLoopMode.commonModes.rawValue, RunLoop.Mode.modalPanel.rawValue as CFString] as CFArray
        CFRunLoopPerformBlock(loop, modes) {
            MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        CFRunLoopWakeUp(loop)
    }

    /// Hooks the runner into SilentKit's cleanup chain. Call once at launch.
    nonisolated static func install() {
        LocalLLM.shared.generate = { path, system, user, maxTokens in
            try await LlamaRunner.shared.generate(model: path, system: system, user: user, maxTokens: maxTokens)
        }
    }

    func generate(model path: URL, system: String, user: String, maxTokens: Int) throws -> String {
        if exit.isQuitting { throw Failure.quitting }
        try load(path)
        guard let model, let context else { throw Failure.context }
        lastUse = Date()
        scheduleUnload()

        llama_memory_clear(llama_get_memory(context), true)
        let vocab = llama_model_get_vocab(model)
        let prompt = Self.prompt(model: model, system: system, user: user)
        var tokens = try Self.tokenize(vocab, prompt)

        let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())   // temperature 0

        var output = Data()
        var batch = tokens.withUnsafeMutableBufferPointer { llama_batch_get_one($0.baseAddress, Int32($0.count)) }
        if llama_decode(context, batch) != 0 { throw Failure.decode }
        for _ in 0..<maxTokens {
            if exit.isQuitting { throw Failure.quitting }
            var next = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, next) { break }
            output.append(Self.piece(vocab, next))
            batch = withUnsafeMutablePointer(to: &next) { llama_batch_get_one($0, 1) }
            if llama_decode(context, batch) != 0 { throw Failure.decode }
        }
        tokens.removeAll()
        return String(decoding: output, as: UTF8.self)
    }

    private func load(_ path: URL) throws {
        if loadedPath == path.path, model != nil, context != nil { return }
        unload()
        guard exit.allowLoad() else { throw Failure.quitting }
        if !Self.backendReady { llama_backend_init(); Self.backendReady = true }
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99
        guard let m = llama_model_load_from_file(path.path, mp) else { throw Failure.load }
        var cp = llama_context_default_params()
        cp.n_ctx = 4096
        cp.n_batch = 2048
        guard let c = llama_init_from_model(m, cp) else { llama_model_free(m); throw Failure.context }
        model = m
        context = c
        loadedPath = path.path
    }

    private func unload() {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil
        model = nil
        loadedPath = nil
    }

    /// Frees the model after five quiet minutes.
    private func scheduleUnload() {
        let stamp = lastUse
        Task {
            try? await Task.sleep(for: .seconds(300))
            if self.lastUse == stamp { self.unload() }
        }
    }

    // MARK: Text helpers

    /// The model's own chat template, with thinking switched off (an empty think block),
    /// as S1-mini's card asks.
    private static func prompt(model: OpaquePointer, system: String, user: String) -> String {
        let template = llama_model_chat_template(model, nil)
        var text: String?
        system.withCString { s in
            user.withCString { u in
                let roleS = strdup("system"), roleU = strdup("user")
                defer { free(roleS); free(roleU) }
                var messages = [llama_chat_message(role: roleS, content: s), llama_chat_message(role: roleU, content: u)]
                var buffer = [CChar](repeating: 0, count: (system.utf8.count + user.utf8.count) * 2 + 512)
                var n = llama_chat_apply_template(template, &messages, 2, true, &buffer, Int32(buffer.count))
                if n > buffer.count {
                    buffer = [CChar](repeating: 0, count: Int(n) + 1)
                    n = llama_chat_apply_template(template, &messages, 2, true, &buffer, Int32(buffer.count))
                }
                if n > 0 { text = String(decoding: buffer[0..<Int(n)].map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            }
        }
        let base = text ?? "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"
        let usesThink = template.map { String(cString: $0).contains("<think>") } ?? true
        return usesThink ? base + "<think>\n\n</think>\n\n" : base
    }

    private static func tokenize(_ vocab: OpaquePointer?, _ text: String) throws -> [llama_token] {
        let count = Int32(text.utf8.count) + 16
        var tokens = [llama_token](repeating: 0, count: Int(count))
        let n = llama_tokenize(vocab, text, Int32(text.utf8.count), &tokens, count, true, true)
        guard n > 0 else { throw Failure.tokenize }
        return Array(tokens[0..<Int(n)])
    }

    private static func piece(_ vocab: OpaquePointer?, _ token: llama_token) -> Data {
        var buffer = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        if n < 0 {
            buffer = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        }
        return n > 0 ? Data(buffer[0..<Int(n)].map { UInt8(bitPattern: $0) }) : Data()
    }
}
