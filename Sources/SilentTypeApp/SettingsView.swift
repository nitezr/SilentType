import ServiceManagement
import SilentKit
import SwiftUI

/// Settings, written so each option says what it does and when you'd change it.
struct SettingsView: View {
    @ObservedObject var engine: DictationEngine
    let open: (AppDelegate.Screen) -> Void

    @State private var cameras: [Camera.Device] = []
    @State private var ollamaState = "Checking…"
    @State private var claudeKey = Keychain.claudeKey ?? ""
    @State private var vocabulary = Vocabulary.load()
    @State private var granted: Set<Permission> = []
    @State private var copied: String?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                howItWorks
                dictation
                cleanup
                vocabularySection
                agents
                permissions
                privacy
            }
            .padding(28)
        }
        .frame(width: 680, height: 760)
        .onAppear(perform: refresh)
    }

    private var settings: SilentKit.Settings { engine.settings }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 14) {
            BrandMark(size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("SilentType").font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Silent dictation: mouth your words, get typed text.").foregroundStyle(.secondary)
            }
            Spacer()
            StatusChip(text: engine.modelReady ? (granted.count == 3 ? "Ready" : "Needs permission") : "Loading model",
                       color: engine.modelReady && granted.count == 3 ? Theme.green : Theme.amber)
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "How it works", detail: "Every dictation goes through these four steps. Nothing happens until you hold the key.")
            Card {
                HowItWorks(keyName: settings.dictationKey.short, engineName: settings.cleanup == .off ? "Basic rules" : "AI")
                Divider().padding(.vertical, 12)
                Label("The camera turns on only while you hold the key. Video stays on this Mac; only text is ever sent to a cloud engine, and only if you pick one.",
                      systemImage: "lock.fill")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var dictation: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Dictation", detail: "How you start a dictation and what SilentType watches.")
            Card {
                OptionRow(title: "Dictation key", help: "Hold it to dictate, release to type. Pick a key you rarely use on its own.") {
                    Picker("", selection: binding(\.dictationKey)) {
                        ForEach(DictationKey.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().frame(width: 190)
                }
                Divider()
                OptionRow(title: "Camera", help: "The camera that can see your face straight on. External webcams work too.") {
                    Picker("", selection: binding(\.cameraID)) {
                        Text("Automatic").tag(String?.none)
                        ForEach(cameras) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    .labelsHidden().frame(width: 190)
                }
                Divider()
                OptionRow(title: "Show result bubble", help: "After typing, briefly shows what was typed at the bottom of the screen. The live mouth preview while you hold the key always shows.") {
                    Toggle("", isOn: binding(\.showPreview)).labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    private var cleanup: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Text cleanup", detail: "Lips can't tell some sounds apart (p/b/m, f/v, t/d/n). A language model picks the sentence you meant.")
            Card {
                Picker("", selection: binding(\.cleanup)) {
                    ForEach(CleanupEngine.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(settings.cleanup.explanation)
                    .font(.callout).foregroundStyle(.secondary).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                if let last = engine.lastEngine {
                    Text("Last dictation used: \(last)").font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 4)
                }

                if [.automatic, .ollama].contains(settings.cleanup) {
                    Divider().padding(.vertical, 8)
                    OptionRow(title: "Ollama model", help: "Status: \(ollamaState). A small instruct model is fastest; qwen3:4b-instruct is a good default.") {
                        TextField("", text: binding(\.ollamaModel)).textFieldStyle(.roundedBorder).frame(width: 190)
                    }
                }
                if [.automatic, .claude].contains(settings.cleanup) {
                    Divider().padding(.vertical, 8)
                    OptionRow(title: "Claude API key", help: "From console.anthropic.com. Stored in your Keychain. Leave empty to never use Claude.") {
                        SecureField("sk-ant-…", text: $claudeKey)
                            .textFieldStyle(.roundedBorder).frame(width: 190)
                            .onSubmit { Keychain.claudeKey = claudeKey.isEmpty ? nil : claudeKey }
                            .onChange(of: claudeKey) { _, value in Keychain.claudeKey = value.isEmpty ? nil : value }
                    }
                }
            }
        }
    }

    private var vocabularySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Vocabulary", detail: "Teach SilentType your names, products and jargon so it spells them right.")
            Card {
                OptionRow(title: "\(vocabulary.words.count) words · \(vocabulary.replacements.count) fixes",
                          help: "Words: terms it should prefer (it also catches lip look-alikes, like “get hub” → GitHub). Fixes: “when you hear X, type Y”.") {
                    Button("Edit vocabulary…") { open(.vocabulary) }.buttonStyle(QuietButtonStyle())
                }
            }
        }
    }

    private var agents: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "AI agents", detail: "Let Claude or ChatGPT manage SilentType for you, like adding 200 words at once or tuning settings.")
            Card {
                Text("SilentType includes a command-line tool, `silenttype`, that also works as an MCP server. Connect it once and ask your assistant things like “add every product name from this doc to my SilentType vocabulary”.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider().padding(.vertical, 10)
                OptionRow(title: "Claude Desktop", help: "Copies the JSON to paste into Settings → Developer → Edit Config.") {
                    copyButton("claude-desktop", AgentSetup.claudeDesktop)
                }
                Divider()
                OptionRow(title: "Claude Code", help: "Copies a one-line command to run in Terminal.") {
                    copyButton("claude-code", AgentSetup.claudeCode)
                }
                Divider()
                OptionRow(title: "ChatGPT (Codex)", help: "Copies a one-line command for the Codex app and CLI.") {
                    copyButton("codex", AgentSetup.codex)
                }
                Divider()
                OptionRow(title: "Terminal", help: "Adds `silenttype` to your PATH so you can run it yourself, e.g. `silenttype import words.txt`.") {
                    copyButton("terminal", AgentSetup.terminal)
                }
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Permissions", detail: "SilentType needs all three to work.")
            Card {
                ForEach(Array(Permission.allCases.enumerated()), id: \.element) { index, permission in
                    if index > 0 { Divider() }
                    OptionRow(title: permission.title, help: permission.why) {
                        if granted.contains(permission) {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green).font(.system(size: 12, weight: .semibold))
                        } else {
                            Button("Allow") { Task { await permission.request(); refresh() } }.buttonStyle(PrimaryButtonStyle())
                        }
                    }
                }
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "History and startup", detail: "")
            Card {
                OptionRow(title: "Keep recent dictations", help: "Saves the last 200 results on this Mac so you can copy them again, and so an AI agent can suggest vocabulary fixes.") {
                    Toggle("", isOn: binding(\.saveHistory)).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                OptionRow(title: "Clear history", help: "Deletes every saved dictation.") {
                    Button("Clear") { History.clear() }.buttonStyle(QuietButtonStyle())
                }
                Divider()
                OptionRow(title: "Open at login", help: "Starts SilentType in the menu bar when you log in.") {
                    Toggle("", isOn: $launchAtLogin).labelsHidden().toggleStyle(.switch)
                        .onChange(of: launchAtLogin) { _, on in
                            try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        }
                }
            }
        }
    }

    // MARK: Helpers

    private func binding<T>(_ path: WritableKeyPath<SilentKit.Settings, T>) -> Binding<T> {
        Binding(get: { engine.settings[keyPath: path] },
                set: { value in engine.update { $0[keyPath: path] = value } })
    }

    private func copyButton(_ id: String, _ text: String) -> some View {
        Button(copied == id ? "Copied" : "Copy setup") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = id
        }
        .buttonStyle(QuietButtonStyle())
    }

    private func refresh() {
        cameras = Camera.devices()
        vocabulary = Vocabulary.load()
        granted = Set(Permission.allCases.filter(\.isGranted))
        let ollama = OllamaCleanup(model: settings.ollamaModel, url: settings.ollamaURL)
        Task { ollamaState = await ollama.isReady() ? "running" : "not running (start the Ollama app)" }
    }
}

/// Setup snippets for connecting AI assistants to the bundled `silenttype` tool.
enum AgentSetup {
    static var cliPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/silenttype").path
    }

    static var claudeDesktop: String {
        """
        {
          "mcpServers": {
            "silenttype": { "command": "\(cliPath)", "args": ["mcp"] }
          }
        }
        """
    }

    static var claudeCode: String { "claude mcp add --scope user silenttype -- \"\(cliPath)\" mcp" }
    static var codex: String { "codex mcp add silenttype -- \"\(cliPath)\" mcp" }
    static var terminal: String { "mkdir -p ~/.local/bin && ln -sf \"\(cliPath)\" ~/.local/bin/silenttype" }
}
