import AppKit
import SilentKit
import SwiftUI

/// The Prompts page. Each prompt is one row with its own AI and its own key; below that, what the
/// dictation key does in each app.
struct PromptsPage: View {
    @ObservedObject var engine: DictationEngine
    @State private var editing: PromptPreset?
    @State private var ai = AIChoices()

    private var detail: String {
        let start = "Press a prompt's key to dictate with it, in any app. Default AI is \(AIChoices.name(engine.settings.cleanup)), set in Models."
        guard engine.settings.cleanup == .s1Mini else { return start }
        return start + " S1-mini only tidies, so Apple Intelligence runs prompts that ask for more."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionTitle(title: "Your prompts", detail: detail)
                Card(rows: true) {
                    ForEach(engine.settings.prompts) { preset in
                        PromptRow(engine: engine, preset: preset, ai: ai) { editing = preset }
                        Divider()
                    }
                    Button { editing = PromptPreset(name: "", instruction: "") } label: {
                        Label("New prompt…", systemImage: "plus")
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.violet).padding(.vertical, Space.m)
                }
                Text("A single key such as Right ⌘ works like your dictation key: \(engine.settings.keyMode.label.lowercased()). A combination such as ⌥1 is pressed once to start and again to finish.")
                    .font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.xs)
            }

            PerAppModes(engine: engine)
        }
        .task { ai = await AIChoices.load(engine.settings) }
        .sheet(item: $editing) { preset in PromptEditor(engine: engine, preset: preset, ai: ai) }
    }
}

/// The AIs a prompt can run on right now: installed Ollama models, and which cloud keys are saved.
struct AIChoices: Equatable {
    /// nil until Ollama has been asked.
    var ollama: [String]?
    var keys: Set<CleanupEngine> = []

    static func load(_ settings: SilentKit.Settings) async -> AIChoices {
        // S1-mini can't follow prompts, so it isn't offered.
        let models = await OllamaCleanup.installedModels(settings: settings).filter { !S1Mini.matches($0) }
        var keys: Set<CleanupEngine> = []
        if Keychain.get(Keychain.openAI) != nil { keys.insert(.openAI) }
        if Keychain.get(Keychain.anthropic) != nil { keys.insert(.anthropic) }
        return AIChoices(ollama: models, keys: keys)
    }

    /// An AI's name without the part in brackets.
    static func name(_ e: CleanupEngine) -> String { e.label.components(separatedBy: " (").first ?? e.label }

    static func defaultModel(_ e: CleanupEngine, _ s: SilentKit.Settings) -> String {
        switch e {
        case .ollama: return s.ollamaModel
        case .openAI: return s.openAIModel
        case .anthropic: return s.anthropicModel
        default: return ""
        }
    }

    /// Why a prompt won't run on the AI it's set to, if it won't.
    func problem(_ p: PromptPreset, _ s: SilentKit.Settings) -> String? {
        switch p.engine {
        case nil:
            return s.cleanup == .off ? "AI cleanup is off in Models, so this prompt does nothing. Pick an AI for it." : nil
        case .openAI?, .anthropic?:
            guard let e = p.engine, ollama != nil, !keys.contains(e) else { return nil }
            return "No \(Self.name(e)) key yet, so Apple Intelligence runs it. Add a key in Models."
        case .ollama?:
            guard let ollama else { return nil }
            let model = (p.model ?? "").isEmpty ? s.ollamaModel : p.model!
            if ollama.isEmpty { return "Ollama isn't running, so Apple Intelligence runs it." }
            return ollama.contains(model) ? nil : "Ollama doesn't have \(model), so Apple Intelligence runs it."
        default: return nil
        }
    }
}

/// Picks the AI and the model for a prompt in one menu.
struct PromptAIMenu: View {
    let settings: SilentKit.Settings
    let ai: AIChoices
    let engine: CleanupEngine?
    let model: String?
    let pick: (CleanupEngine?, String?) -> Void
    /// Asks for a model name that isn't listed.
    let other: (CleanupEngine) -> Void

    var body: some View {
        Menu {
            choice("Default (\(AIChoices.name(settings.cleanup)))", nil, nil)
            Divider()
            choice("Apple Intelligence", .appleIntelligence, nil)
            Menu("Ollama, on this Mac") {
                ForEach(ai.ollama ?? [], id: \.self) { choice($0, .ollama, $0) }
                if (ai.ollama ?? []).isEmpty { Text("Ollama isn't running or has no models") }
            }
            cloud(.openAI)
            cloud(.anthropic)
        } label: {
            Text(label).lineLimit(1).truncationMode(.middle)
        }
        .help("The AI that runs this prompt")
    }

    private var label: String {
        guard let engine else { return "Default AI" }
        if engine == .appleIntelligence { return "Apple Intelligence" }
        let m = (model ?? "").isEmpty ? AIChoices.defaultModel(engine, settings) : model!
        return m.isEmpty ? AIChoices.name(engine) : m
    }

    private func choice(_ title: String, _ e: CleanupEngine?, _ m: String?) -> some View {
        let current = (model ?? "").isEmpty ? engine.map { AIChoices.defaultModel($0, settings) } : model
        let on = engine == e && (m == nil || m == current)
        return Toggle(title, isOn: Binding(get: { on }, set: { _ in pick(e, m) }))
    }

    private func cloud(_ e: CleanupEngine) -> some View {
        Menu("\(AIChoices.name(e)), cloud") {
            if ai.keys.contains(e) {
                let own = AIChoices.defaultModel(e, settings)
                ForEach([own] + CloudModels.list(for: e).filter { $0 != own }, id: \.self) { choice($0, e, $0) }
                Divider()
                Button("Other model…") { other(e) }
            } else {
                Button("Add your \(AIChoices.name(e)) key in Models…", action: Self.openKeys)
            }
        }
    }

    static func openKeys() {
        NotificationCenter.default.post(name: .openMainPage, object: MainWindow.Page.models.rawValue)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: .openModelsSection, object: "cleanup")
        }
    }
}

/// One prompt: click its name to edit it, or change its AI and key right here.
private struct PromptRow: View {
    @ObservedObject var engine: DictationEngine
    let preset: PromptPreset
    let ai: AIChoices
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.m) {
                Button(action: edit) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(preset.name).font(Typo.rowTitle).lineLimit(1)
                        Text(detail).font(Typo.help).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Edit this prompt")

                PromptAIMenu(settings: engine.settings, ai: ai, engine: preset.engine, model: preset.model,
                             pick: { e, m in change { $0.engine = e; $0.model = m } }, other: { _ in edit() })
                    .controlSize(.small).frame(width: 150)

                ShortcutRecorder(engine: engine, name: shortcutName, value: preset.shortcut,
                                 others: engine.settings.namedShortcuts.filter { $0.key != shortcutName }, single: true) { c in
                    change { $0.shortcut = c }
                }
                .frame(width: 142, alignment: .trailing)

                Menu {
                    Button("Edit…", action: edit)
                    Button("Duplicate", action: duplicate)
                    Divider()
                    Button("Delete", role: .destructive, action: delete)
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20)
                    .help("Edit, duplicate or delete")
            }
            if let problem {
                Text(problem).font(Typo.help).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Space.s)
        .frame(minHeight: 44)
    }

    private var shortcutName: String { "\u{201C}\(preset.name)\u{201D} prompt" }

    private var detail: String {
        guard engine.settings.languages.count > 1, let l = preset.language, engine.settings.languages.contains(l) else { return preset.instruction }
        return "\(Languages.name(l)) · \(preset.instruction)"
    }

    private var problem: String? {
        if engine.settings.keyClash(preset) { return "\(preset.shortcut!.label) is your dictation key, so it can't start this prompt. Pick another key." }
        return ai.problem(preset, engine.settings)
    }

    private func change(_ edit: (inout PromptPreset) -> Void) {
        engine.update { s in
            guard let i = s.prompts.firstIndex(where: { $0.id == preset.id }) else { return }
            edit(&s.prompts[i])
        }
    }

    private func duplicate() {
        engine.update { s in
            guard let i = s.prompts.firstIndex(where: { $0.id == preset.id }) else { return }
            var copy = s.prompts[i]
            copy.id = UUID().uuidString
            copy.name += " copy"
            copy.shortcut = nil
            s.prompts.insert(copy, at: i + 1)
        }
    }

    private func delete() {
        engine.update { s in
            s.prompts.removeAll { $0.id == preset.id }
            if s.defaultPrompt == preset.id { s.defaultPrompt = nil }
            s.appPrompts = s.appPrompts.filter { $0.value != preset.id }
        }
    }
}

/// Write or change a prompt, pick its key and AI, and try it on your last dictation.
struct PromptEditor: View {
    @ObservedObject var engine: DictationEngine
    let ai: AIChoices
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PromptPreset
    @State private var otherModel = false
    private let original: PromptPreset

    init(engine: DictationEngine, preset: PromptPreset, ai: AIChoices) {
        self.engine = engine
        self.ai = ai
        original = preset
        _draft = State(initialValue: preset)
    }

    private var isNew: Bool { !engine.settings.prompts.contains { $0.id == original.id } }
    private var name: String { draft.name.trimmingCharacters(in: .whitespaces) }
    private var instruction: String { draft.instruction.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(isNew ? "New prompt" : "Edit prompt").font(.title3.weight(.semibold))

            if isNew {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Start from an idea, or write your own").font(Typo.help).foregroundStyle(.secondary)
                    HStack(spacing: Space.s) {
                        ForEach(PromptPreset.ideas) { idea in
                            Button(idea.name) { draft.name = idea.name; draft.instruction = idea.instruction }
                                .buttonStyle(.bordered).controlSize(.small).fixedSize()
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Space.s) {
                Text("Name").font(Typo.rowTitle)
                TextField("Polished email", text: $draft.name).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text("What should the AI do?").font(Typo.rowTitle)
                TextEditor(text: $draft.instruction)
                    .font(Typo.body).frame(height: 72).padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            }

            Card(rows: true) {
                OptionRow(title: "Key", help: "One key, like Right ⌘, or a combination, like ⌥1.") {
                    ShortcutRecorder(engine: engine, name: "\u{201C}\(name)\u{201D} prompt", value: draft.shortcut,
                                     others: engine.settings.namedShortcuts.filter { $0.key != "\u{201C}\(original.name)\u{201D} prompt" },
                                     single: true) { draft.shortcut = $0 }
                }
                Divider()
                OptionRow(title: "AI", help: aiHelp) {
                    VStack(alignment: .trailing, spacing: Space.s) {
                        PromptAIMenu(settings: engine.settings, ai: ai, engine: draft.engine, model: draft.model,
                                     pick: { draft.engine = $0; draft.model = $1; otherModel = false },
                                     other: { draft.engine = $0; draft.model = nil; otherModel = true })
                            .frame(width: 190)
                        if otherModel {
                            TextField("Model name", text: Binding(get: { draft.model ?? "" }, set: { draft.model = $0 }))
                                .textFieldStyle(.roundedBorder).frame(width: 190)
                        }
                    }
                }
                if engine.settings.languages.count > 1 {
                    Divider()
                    OptionRow(title: "Language", help: "What you speak when you use this prompt's key.") {
                        Picker("", selection: $draft.language) {
                            Text("Same as the app").tag(String?.none)
                            Divider()
                            ForEach(engine.settings.languages, id: \.self) { Text(Languages.name($0)).tag(String?.some($0)) }
                        }.labelsHidden().frame(width: 190)
                    }
                }
            }

            if !instruction.isEmpty { TryItBox(engine: engine, style: .standard, preset: cleaned) }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(name.isEmpty || instruction.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear {
            // A language you no longer dictate in falls back to the app's.
            if let l = draft.language, !engine.settings.languages.contains(l) { draft.language = nil }
        }
    }

    private var aiHelp: String {
        if let problem = ai.problem(cleaned, engine.settings) { return problem }
        return (draft.engine ?? engine.settings.cleanup).explanation
    }

    private var cleaned: PromptPreset {
        var p = draft
        p.name = name
        p.instruction = instruction
        let m = draft.model?.trimmingCharacters(in: .whitespaces) ?? ""
        p.model = m.isEmpty ? nil : m
        return p
    }

    private func save() {
        let saved = cleaned
        engine.update { s in
            if let i = s.prompts.firstIndex(where: { $0.id == saved.id }) { s.prompts[i] = saved } else { s.prompts.append(saved) }
        }
        dismiss()
    }
}
