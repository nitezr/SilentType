import AppKit
import SilentKit
import SwiftUI

/// What the dictation key does in each app: "All other apps" plus the apps you added, each with a
/// tone, a prompt and a private switch. Click a row to edit it and try it on your own words.
struct PerAppModes: View {
    @ObservedObject var engine: DictationEngine
    @State private var editing: ModeTarget?
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Dictation key", detail: "What \(engine.settings.dictationKeyLabel) does in each app. Chat can be casual, email formal, code exact. Click an app to change it.")
            Card(rows: true) {
                VStack(spacing: 0) {
                    row(.everythingElse)
                    ForEach(apps, id: \.self) { id in
                        Divider()
                        row(.app(id))
                    }
                    Divider()
                    Button { picking = true } label: {
                        Label("Add app…", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.violet)
                    .padding(.vertical, 10)
                }
            }
        }
        .sheet(item: $editing) { target in AppModeSheet(engine: engine, target: target) }
        .sheet(isPresented: $picking) {
            AppPickerSheet(exclude: Set(apps)) { id in add(id) }
        }
    }

    private var apps: [String] {
        let list = OutputRules.modeApps(settings: engine.settings) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        guard engine.settings.modeApps == nil else { return list }
        return list.sorted { AppInfo.name($0).localizedCaseInsensitiveCompare(AppInfo.name($1)) == .orderedAscending }
    }

    private func row(_ target: ModeTarget) -> some View {
        Button { editing = target } label: {
            HStack(spacing: 12) {
                AppIcon(target: target).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.name).font(.body.weight(.medium)).lineLimit(1)
                    Text(summary(target)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func summary(_ target: ModeTarget) -> String {
        let s = engine.settings
        switch target {
        case .everythingElse:
            return promptName(s.defaultPrompt ?? "", fallback: Self.plain)
        case .app(let id):
            let style = OutputRules.style(for: id, settings: s)
            var parts = [style.label]
            // Apps set to Exactly as said skip the AI, so there's no prompt to name.
            if style != .verbatim { parts.append(promptName(s.appPrompts[id] ?? s.defaultPrompt ?? "", fallback: Self.plain)) }
            if s.languages.count > 1, let l = s.appLanguages[id], s.languages.contains(l) { parts.append(Languages.name(l)) }
            if s.privateApps.contains(id) { parts.append("Private") }
            return parts.joined(separator: " · ")
        }
    }

    /// What happens with no prompt: fillers, punctuation and capitals only.
    static let plain = "Just tidy up"

    private func promptName(_ id: String, fallback: String) -> String {
        return engine.settings.prompts.first { $0.id == id }?.name ?? fallback
    }

    /// The first edit turns the starter list into your own list, keeping the starter styles.
    private func add(_ id: String) {
        let current = apps
        engine.update { s in
            if s.modeApps == nil {
                for app in current where s.appStyles[app] == nil { if let d = OutputRules.defaults[app] { s.appStyles[app] = d } }
            }
            var list = current
            if !list.contains(id) { list.append(id) }
            s.modeApps = list
        }
        editing = .app(id)
    }
}

enum ModeTarget: Identifiable, Hashable {
    case everythingElse
    case app(String)

    var id: String { if case .app(let b) = self { return b } else { return "*" } }

    var name: String {
        switch self {
        case .everythingElse: return "All other apps"
        case .app(let id): return AppInfo.name(id)
        }
    }
}

enum AppInfo {
    static func name(_ id: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return id
    }

    static func icon(_ id: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

struct AppIcon: View {
    let target: ModeTarget
    var body: some View {
        switch target {
        case .everythingElse:
            Image(systemName: "square.grid.2x2.fill").font(.system(size: 15)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .app(let id):
            if let icon = AppInfo.icon(id) { Image(nsImage: icon).resizable().interpolation(.high) }
            else { Image(systemName: "app.dashed").foregroundStyle(.secondary) }
        }
    }
}

/// Edit one app's mode, with a Try it box underneath.
struct AppModeSheet: View {
    @ObservedObject var engine: DictationEngine
    let target: ModeTarget
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AppIcon(target: target).frame(width: 36, height: 36)
                Text(target.name).font(.title3.weight(.semibold))
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                if case .app = target {
                    GridRow {
                        Text("Tone").font(.callout.weight(.medium)).gridColumnAlignment(.trailing)
                        Picker("", selection: styleBinding) {
                            ForEach(AppStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 220)
                    }
                }
                GridRow {
                    Text("Prompt").font(.callout.weight(.medium))
                    Picker("", selection: promptBinding) {
                        if case .app = target { Text("Same as all other apps").tag("") }
                        Text(PerAppModes.plain).tag(target == .everythingElse ? "" : "none")
                        ForEach(engine.settings.prompts) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 220).disabled(target != .everythingElse && style == .verbatim)
                }
                if case .app = target, engine.settings.languages.count > 1 {
                    GridRow {
                        Text("Language").font(.callout.weight(.medium))
                        Picker("", selection: languageBinding) {
                            Text("Main language (\(Languages.name(engine.settings.primaryLanguage)))").tag("")
                            Divider()
                            ForEach(engine.settings.languages, id: \.self) { Text(Languages.name($0)).tag($0) }
                        }.labelsHidden().frame(width: 220)
                    }
                }
                if case .app = target {
                    GridRow {
                        Text("Private").font(.callout.weight(.medium))
                        Toggle("Never read screen context in this app", isOn: privateBinding).toggleStyle(.checkbox)
                    }
                }
            }
            if case .app = target {
                Text(style == .verbatim ? "No AI in this app, so its prompt is skipped. A prompt's own key still works here." : style.instruction).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            TryItBox(engine: engine, style: style, preset: preset)

            HStack {
                if case .app(let id) = target {
                    Button("Remove app", role: .destructive) { remove(id); dismiss() }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 540)
    }

    private var style: AppStyle {
        if case .app(let id) = target { return OutputRules.style(for: id, settings: engine.settings) }
        return .standard
    }

    private var preset: PromptPreset? {
        switch target {
        case .everythingElse: return engine.settings.prompt(for: nil)
        case .app(let id): return engine.settings.prompt(for: id)
        }
    }

    private var styleBinding: Binding<AppStyle> {
        Binding(get: { style }, set: { v in if case .app(let id) = target { engine.update { $0.appStyles[id] = v } } })
    }

    private var promptBinding: Binding<String> {
        switch target {
        case .everythingElse:
            return Binding(get: { engine.settings.defaultPrompt ?? "" },
                           set: { v in engine.update { $0.defaultPrompt = v.isEmpty ? nil : v } })
        case .app(let id):
            return Binding(get: { engine.settings.appPrompts[id] ?? "" },
                           set: { v in engine.update { $0.appPrompts[id] = v.isEmpty ? nil : v } })
        }
    }

    private var languageBinding: Binding<String> {
        guard case .app(let id) = target else { return .constant("") }
        return Binding(get: { engine.settings.appLanguages[id] ?? "" },
                       set: { v in engine.update { $0.appLanguages[id] = v.isEmpty ? nil : v } })
    }

    private var privateBinding: Binding<Bool> {
        guard case .app(let id) = target else { return .constant(false) }
        return Binding(get: { engine.settings.privateApps.contains(id) },
                       set: { v in engine.update { s in
                           if v { if !s.privateApps.contains(id) { s.privateApps.append(id) } } else { s.privateApps.removeAll { $0 == id } }
                       } })
    }

    private func remove(_ id: String) {
        let current = OutputRules.modeApps(settings: engine.settings) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        engine.update { s in
            if s.modeApps == nil {
                for app in current where s.appStyles[app] == nil { if let d = OutputRules.defaults[app] { s.appStyles[app] = d } }
            }
            s.modeApps = current.filter { $0 != id }
            s.appStyles[id] = nil
            s.appPrompts[id] = nil
            s.appLanguages[id] = nil
        }
    }
}

/// Type or paste text, run it through cleanup, and see what would be typed.
struct TryItBox: View {
    @ObservedObject var engine: DictationEngine
    let style: AppStyle
    let preset: PromptPreset?

    @State private var input = ""
    @State private var output: String?
    @State private var meta = ""
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try it").font(.callout.weight(.medium))
            TextEditor(text: $input)
                .font(.body)
                .frame(height: 64)
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            HStack(spacing: 10) {
                Button { run() } label: { Label("Run", systemImage: "play.fill") }
                    .disabled(running || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if running { ProgressView().controlSize(.small) }
                Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let output {
                Text(highlighted(output))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text("Highlighted words were changed or added.").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .onAppear {
            if input.isEmpty {
                input = engine.last?.raw.first ?? "um so I think we should uh ship the new build tomorrow and you know tell the team"
            }
        }
    }

    private func run() {
        running = true
        output = nil
        let text = input
        Task {
            let r = await engine.preview(text, style: style, preset: preset)
            output = r.text
            meta = "\(r.engine) · \(String(format: "%.1f", r.seconds)) s" + (r.problem.map { " · \($0)" } ?? "")
            running = false
        }
    }

    /// Marks words in the result that weren't in what you typed.
    private func highlighted(_ result: String) -> AttributedString {
        let said = Set(input.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        var out = AttributedString()
        for (i, word) in result.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { out += AttributedString(" ") }
            var piece = AttributedString(String(word))
            let core = word.lowercased().filter { $0.isLetter || $0.isNumber }
            if !core.isEmpty && !said.contains(core) {
                piece.foregroundColor = Theme.violet
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            out += piece
        }
        return out
    }
}

/// Searchable list of apps: running ones first, then everything in Applications.
struct AppPickerSheet: View {
    let exclude: Set<String>
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var apps: [(id: String, name: String, running: Bool)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add an app").font(.title3.weight(.semibold))
            SearchField(text: $search)
            List(filtered, id: \.id) { app in
                Button {
                    pick(app.id)
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        AppIcon(target: .app(app.id)).frame(width: 22, height: 22)
                        Text(app.name)
                        Spacer()
                        if app.running { Text("Open").font(.caption).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .frame(height: 340)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task { apps = await Self.load(exclude: exclude) }
    }

    private var filtered: [(id: String, name: String, running: Bool)] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    static func load(exclude: Set<String>) async -> [(id: String, name: String, running: Bool)] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let id = app.bundleIdentifier else { return nil }
                return (id, app.localizedName ?? id)
            }
        let installed: [(String, String)] = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        NSHomeDirectory() + "/Applications"]
            var found: [(String, String)] = []
            for dir in dirs {
                for item in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                    let url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                    if let id = Bundle(url: url)?.bundleIdentifier { found.append((id, String(item.dropLast(4)))) }
                }
            }
            return found
        }.value
        var seen = exclude.union([Bundle.main.bundleIdentifier ?? ""])
        var result: [(id: String, name: String, running: Bool)] = []
        for (id, name) in running.sorted(by: { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }) where !seen.contains(id) {
            seen.insert(id); result.append((id, name, true))
        }
        for (id, name) in installed.sorted(by: { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }) where !seen.contains(id) {
            seen.insert(id); result.append((id, name, false))
        }
        return result
    }
}
