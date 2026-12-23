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
        !Learning.words(label).isEmpty && matches(label, language: Languages.english)
    }

    /// False when `text` is clearly in another language than the one you dictate in. `names` are
    /// words of yours that belong to no language, such as people and products.
    public static func matches(_ text: String, language: String, ignoring names: [String] = []) -> Bool {
        let own = Set(names.flatMap(Learning.words))
        let plain = own.isEmpty ? text
            : text.split(whereSeparator: \.isWhitespace).filter { !Set(Learning.words(String($0))).isSubset(of: own) }.joined(separator: " ")
        guard Learning.words(plain).count >= shortest else { return true }
        #if canImport(NaturalLanguage)
        let wanted = NLLanguage(rawValue: Languages.code(language))
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(plain)
        let guesses = recognizer.languageHypotheses(withMaximum: 5)
        guard let top = guesses.max(by: { $0.value < $1.value }), top.key != wanted else { return true }
        return top.value < 0.6 || (guesses[wanted] ?? 0) > 0.15
        #else
        return true
        #endif
    }
}
