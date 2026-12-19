import AppKit
import UniformTypeIdentifiers
import Combine
import SilentKit
import SwiftUI

/// Edit your words and fixes. Changes save straight away and are picked up by the next dictation.
struct VocabularyView: View {
    enum Tab: String, CaseIterable { case words = "Words", fixes = "Fixes" }

    /// Inside the main window the sidebar already names the page and gives the padding.
    var embedded = false

    @State private var vocabulary = Vocabulary.load()
    @State private var tab = Tab.words
    @State private var newWord = ""
    @State private var heard = ""
    @State private var write = ""
    @State private var showImport = false
    @State private var importText = ""
    @State private var importResult: String?
    @State private var filter = ""
    @State private var learn = SilentKit.Settings.load().learnCorrections
    @State private var ask = SilentKit.Settings.load().askBeforeLearning
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if !embedded {
                    Text("Vocabulary").font(.system(size: 20, weight: .bold, design: .rounded))
                }
                Text(tab == .words
                     ? "Names, products and jargon. SilentType prefers these spellings and catches lip look-alikes (“get hub” → GitHub)."
                     : "When SilentType keeps typing the wrong thing, add a fix: what it typed → what you meant. Best for short names.")
                    .font(Typo.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, embedded ? -(Space.xl - Space.xs) : 0)
            HStack(spacing: 10) {
                PageTabs(items: Tab.allCases.map { ($0.rawValue, $0) }, selection: $tab)
                Spacer(minLength: 16)
                SearchField(text: $filter).frame(width: 180)
                Menu {
                    Button("Bulk add…") { showImport = true }
                    Divider()
                    Button("Import JSON…", action: importJSON)
                    Button("Export JSON…", action: exportJSON)
                } label: {
                    Label("Add & import", systemImage: "square.and.arrow.down")
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .fixedSize()
                .help("Paste many words at once, or import and export your words and fixes as JSON")
            }
            .controlSize(.regular)

            Card(rows: true) {
                OptionRow(title: "Learn from my corrections",
                          help: "When you respell a word SilentType just typed (pria → Priya), it notices and adds the fix here. It reads only the field it typed into, for about 40 seconds, never password fields or private apps.") {
                    Toggle("", isOn: $learn).labelsHidden().toggleStyle(.switch)
                        .onChange(of: learn) { _, v in saveSetting { $0.learnCorrections = v } }
                }
                if learn {
                    Divider()
                    OptionRow(title: "Ask before adding", help: "Shows “Remember ‘Priya’?” with Add and Not now. Turn off to add fixes straight away.") {
                        Toggle("", isOn: $ask).labelsHidden().toggleStyle(.switch)
                            .onChange(of: ask) { _, v in saveSetting { $0.askBeforeLearning = v } }
                    }
                }
            }

            if tab == .words { wordsTab } else { fixesTab }

            if let importResult {
                Text(importResult).font(.system(size: 12)).foregroundStyle(Theme.green)
            }
        }
        .padding(embedded ? 0 : 24)
        .frame(minWidth: embedded ? 0 : 560, minHeight: embedded ? 0 : 480, alignment: .topLeading)
        .onReceive(tick) { _ in
            let fresh = Vocabulary.load()   // an AI agent may have changed it
            if fresh != vocabulary { vocabulary = fresh }
        }
        .sheet(isPresented: $showImport) { importSheet }
    }

    // MARK: Tabs

    private var wordsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Add a word, e.g. Kubernetes", text: $newWord)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addWord)
                Button("Add", action: addWord).buttonStyle(PrimaryButtonStyle()).disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            listBox(empty: "No words yet. Add the names and terms you type often.") {
                ForEach(vocabulary.words.filter(matches), id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        removeButton { change { $0.remove(words: [word]) } }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private var fixesTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("It typed…  e.g. pria", text: $heard).textFieldStyle(.roundedBorder)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField("You meant…  e.g. Priya", text: $write).textFieldStyle(.roundedBorder).onSubmit(addFix)
                Button("Add", action: addFix).buttonStyle(PrimaryButtonStyle())
                    .disabled(heard.trimmingCharacters(in: .whitespaces).isEmpty || write.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            listBox(empty: "No fixes yet.") {
                ForEach(vocabulary.replacements.filter { matches($0.heard) || matches($0.write) }, id: \.self) { fix in
                    HStack {
                        Text(fix.heard).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.tertiary)
                        Text(fix.write).fontWeight(.medium)
                        Spacer()
                        removeButton { change { $0.remove(heard: [fix.heard]) } }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bulk add").font(.system(size: 17, weight: .bold))
            Text("Paste one entry per line. Plain lines become words; lines like `pria -> Priya` become fixes. Commas also separate words.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $importText)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                .frame(height: 220)
            HStack {
                Spacer()
                Button("Cancel") { showImport = false }.buttonStyle(QuietButtonStyle())
                Button("Add all") {
                    var counts = (words: 0, fixes: 0)
                    change { counts = $0.importText(importText) }
                    importResult = "Added \(counts.words) words and \(counts.fixes) fixes."
                    importText = ""
                    showImport = false
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(22)
        .frame(width: 480)
    }

    // MARK: Helpers

    private func listBox<Content: View>(empty: String, @ViewBuilder content: () -> Content) -> some View {
        let isEmpty = tab == .words ? vocabulary.words.isEmpty : vocabulary.replacements.isEmpty
        return Group {
            if isEmpty {
                Text(empty).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List { content() }.listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
        .frame(minHeight: 340, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardStroke))
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.plain).help("Remove")
    }

    private func matches(_ text: String) -> Bool {
        filter.isEmpty || text.localizedCaseInsensitiveContains(filter)
    }

    private func change(_ edit: (inout Vocabulary) -> Void) {
        var fresh = Vocabulary.load()
        edit(&fresh)
        try? fresh.save()
        vocabulary = fresh
    }

    private func addWord() {
        let words = newWord.split(separator: ",").map(String.init)
        change { $0.add(words: words) }
        newWord = ""
    }

    /// Exports words and fixes as `{"words": [...], "replacements": [{"heard": ..., "write": ...}]}`.
    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SilentType Vocabulary.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(Vocabulary.load()).write(to: url, options: .atomic)
            importResult = "Exported \(vocabulary.words.count) words and \(vocabulary.replacements.count) fixes."
        } catch { importResult = "Couldn't export: \(error.localizedDescription)" }
    }

    /// Imports the same format and merges it in (duplicates are skipped). A plain JSON array of
    /// words also works.
    private func saveSetting(_ change: (inout SilentKit.Settings) -> Void) {
        var s = SilentKit.Settings.load()
        change(&s)
        try? s.save()
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let incoming: Vocabulary
        if let v = try? JSONDecoder().decode(Vocabulary.self, from: data) {
            incoming = v
        } else if let words = try? JSONDecoder().decode([String].self, from: data) {
            incoming = Vocabulary(words: words)
        } else {
            importResult = "That file isn't a SilentType vocabulary JSON."
            return
        }
        var addedWords = 0, addedFixes = 0
        change {
            addedWords = $0.add(words: incoming.words).count
            addedFixes = $0.add(replacements: incoming.replacements)
        }
        importResult = "Imported \(addedWords) new words and \(addedFixes) new fixes."
    }

    private func addFix() {
        let fix = Vocabulary.Replacement(heard: heard, write: write)
        change { $0.add(replacements: [fix]) }
        heard = ""
        write = ""
    }
}
