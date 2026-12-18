import SilentTypeAppCore
import SwiftUI

/// Settings → Vocabulary: your names and terms, and fixes for words SilentType keeps getting wrong.
/// Everything is saved to words.txt as you edit, so the next dictation uses it.
struct VocabularyView: View {
    static let size = NSSize(width: 480, height: 560)

    struct Fix: Identifiable, Equatable {
        let id = UUID()
        var heard: String
        var wanted: String
    }

    @State private var terms: [String] = []
    @State private var fixes: [Fix] = []
    @State private var newTerm = ""
    @State private var newHeard = ""
    @State private var newWanted = ""
    var onOpenFile: () -> Void = {}

    var body: some View {
        Form {
            Section {
                ForEach(terms, id: \.self) { term in
                    HStack {
                        Text(term)
                        Spacer()
                        Button(role: .destructive) { remove(term: term) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(term)")
                    }
                }
                HStack {
                    TextField("Add a name or term, e.g. GitHub", text: $newTerm)
                        .onSubmit(addTerm)
                    Button("Add", action: addTerm)
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Your words")
            } footer: {
                SectionFooter("Names, products and jargon, written the way you want them typed. SilentType "
                              + "prefers them and catches look-alikes on the lips, like \"get hub\" for GitHub.")
            }

            Section {
                ForEach($fixes) { $fix in
                    HStack(spacing: Space.xs) {
                        TextField("SilentType typed", text: $fix.heard)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        TextField("You meant", text: $fix.wanted)
                        Button(role: .destructive) { fixes.removeAll { $0.id == fix.id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack(spacing: Space.xs) {
                    TextField("SilentType typed", text: $newHeard)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("You meant", text: $newWanted)
                        .onSubmit(addFix)
                    Button("Add", action: addFix)
                        .disabled(newHeard.trimmingCharacters(in: .whitespaces).isEmpty
                                  || newWanted.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Fixes")
            } footer: {
                SectionFooter("For a mistake that keeps coming back. Each fix is applied before and after cleanup.")
            }

            Section {
                LabeledContent("words.txt") {
                    Button("Open in Editor", action: onOpenFile)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onChange(of: fixes) { save() }
    }

    private func load() {
        let contents = Storage.wordsFile()
        let parsed = Vocab.parseFixes(contents)
        let targets = Set(parsed.map { $0.wanted.lowercased() })
        terms = Vocab.parse(contents).filter { !targets.contains($0.lowercased()) }
        fixes = parsed.map { Fix(heard: $0.heard, wanted: $0.wanted) }
    }

    private func save() {
        let kept = fixes.filter { !$0.heard.trimmingCharacters(in: .whitespaces).isEmpty
            && !$0.wanted.trimmingCharacters(in: .whitespaces).isEmpty }
        Storage.saveVocabulary(terms: terms, fixes: kept.map { (heard: $0.heard, wanted: $0.wanted) })
    }

    private func addTerm() {
        let t = newTerm.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        if !terms.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { terms.append(t) }
        newTerm = ""
        save()
    }

    private func remove(term: String) {
        terms.removeAll { $0 == term }
        save()
    }

    private func addFix() {
        let h = newHeard.trimmingCharacters(in: .whitespaces), w = newWanted.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, !w.isEmpty else { return }
        fixes.append(Fix(heard: h, wanted: w))  // onChange saves
        newHeard = ""
        newWanted = ""
    }
}

private struct SectionFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
