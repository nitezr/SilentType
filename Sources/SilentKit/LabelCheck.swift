import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Whether the words saved with a lip clip can be trusted.
///
/// The voice model sometimes writes nonsense in another language when it hears noise or half a
/// word. A clip labelled that way teaches the lip model the wrong words, and it can never be read
/// "right", so it also drags the score down. This looks at the label only, never at what the lip
/// model says, so leaving clips out this way is fair for scoring too.
public enum LabelCheck {
    /// Names and single words are too short to tell a language from.
    static let shortest = 3

    /// False when the label is clearly in a language other than English.
    public static func trusted(_ label: String) -> Bool {
        let words = Learning.words(label)
        guard !words.isEmpty else { return false }
        guard words.count >= shortest else { return true }
        #if canImport(NaturalLanguage)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(label)
        let guesses = recognizer.languageHypotheses(withMaximum: 3)
        guard let top = guesses.max(by: { $0.value < $1.value }), top.key != .english else { return true }
        return top.value < 0.6 || (guesses[.english] ?? 0) > 0.15
        #else
        return true
        #endif
    }
}
