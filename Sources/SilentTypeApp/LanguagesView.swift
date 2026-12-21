import SilentKit
import SwiftUI

/// Settings › General › Languages: your main language and an optional second one, with which
/// engine hears each and whether the lip model can learn it.
struct LanguagesSection: View {
    @ObservedObject var engine: DictationEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Languages", detail: "English by default. Add a second language, then choose which one each app, AI prompt or shortcut uses.")
            Card(rows: true) {
                OptionRow(title: "Main language", help: help(engine.settings.primaryLanguage)) {
                    Picker("", selection: Binding(get: { engine.settings.primaryLanguage }, set: setMain)) {
                        ForEach(Languages.all) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 190)
                }
                Divider()
                OptionRow(title: "Second language", help: engine.settings.secondLanguage.map(help)
                          ?? "Optional. Pick one to dictate in two languages.") {
                    Picker("", selection: Binding(get: { engine.settings.secondLanguage ?? "" }, set: setSecond)) {
                        Text("None").tag("")
                        Divider()
                        ForEach(Languages.all.filter { $0.id != engine.settings.primaryLanguage }) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 190)
                }
            }
            if let second = engine.settings.secondLanguage {
                Text("The dictation key uses each app's language (Writing style \u{203A} Per-app modes), otherwise \(Languages.name(engine.settings.primaryLanguage)). For \(Languages.name(second)) anywhere, set its shortcut in Shortcuts, or give an AI prompt its own language and shortcut.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { engine.refreshLanguages() }
    }

    private func help(_ id: String) -> String {
        let name = Languages.name(id)
        let voice = engine.routeLabel(id).map { "Heard by \($0)." }
            ?? "Nothing on this Mac can hear \(name) yet: pick a voice model that covers it in Models."
        let lips = Languages.lipsRead(id)
            ? "Lips are learned as you dictate."
            : "Lip clips are saved for a future \(name) lip model; Silent mode is English only for now."
        return voice + " " + lips
    }

    private func setMain(_ id: String) {
        engine.update { s in
            if let second = s.secondLanguage {
                // Picking your second language as the main one swaps them.
                s.languages = id == second ? [id, s.primaryLanguage] : [id, second]
            } else {
                s.languages = [id]
            }
            s.appLanguages = s.appLanguages.filter { s.languages.contains($0.value) }
        }
    }

    private func setSecond(_ id: String) {
        engine.update { s in
            s.languages = id.isEmpty ? [s.primaryLanguage] : [s.primaryLanguage, id]
            // Per-app and prompt choices for a language you removed fall back to the main one.
            s.appLanguages = s.appLanguages.filter { s.languages.contains($0.value) }
        }
    }
}
