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

    /// The part of `heard` that a video shows when it starts after the sound. `rest` is the same
    /// recording heard again from where the video starts, so it can miss opening words but also
    /// mishear others. Only missing opening words are taken off; the other words stay as first heard.
    /// nil when the two hearings disagree so much that neither is a safe label.
    public static func seen(_ heard: String, rest: String) -> String? {
        let words = heard.split(whereSeparator: \.isWhitespace)
        var best = (skipped: 0, match: 0.0)
        for skipped in 0..<min(words.count, 8) {
            let match = Learning.wordAccuracy(reference: words.dropFirst(skipped).joined(separator: " "), hypothesis: rest)
            if match > best.match { best = (skipped, match) }
        }
        return best.match >= 0.6 ? words.dropFirst(best.skipped).joined(separator: " ") : nil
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

/// Why a voice dictation left no lip clip to learn from. Only the reason is kept, never the words.
public enum ClipSkip: String, Codable, Sendable {
    /// The camera gave no picture of your mouth.
    case noVideo
    /// Your mouth was in view for too little of the dictation.
    case faceNotSeen
    /// No voice was heard, so there are no words to learn from.
    case notHeard
    /// It couldn't tell which words the video shows.
    case wordsUnclear
    /// The words don't look like the language you dictate in.
    case otherLanguage
    /// The clip couldn't be written to disk.
    case notSaved

    /// The share of camera pictures that must show your mouth.
    public static let faceNeeded = 0.6

    /// Before the words are looked at: nil when the video is good enough to learn from.
    public static func video(hasFrames: Bool, faceShare: Double, heard: Bool) -> ClipSkip? {
        if !hasFrames { return .noVideo }
        if faceShare <= faceNeeded { return .faceNotSeen }
        return heard ? nil : .notHeard
    }

    /// nil when `label` is safe to learn from. `lipsRead`: whether the lip model reads the language.
    public static func words(_ label: String, lipsRead: Bool) -> ClipSkip? {
        if label.isEmpty { return .wordsUnclear }
        return !lipsRead || LabelCheck.trusted(label) ? nil : .otherLanguage
    }

    public var explanation: String {
        switch self {
        case .noVideo: return "No mouth clip: the camera didn't see your mouth"
        case .faceNotSeen: return "No mouth clip: your mouth was out of view too much"
        case .notHeard: return "No mouth clip: your voice wasn't heard"
        case .wordsUnclear: return "No mouth clip: it wasn't sure which words the video shows"
        case .otherLanguage: return "No mouth clip: the words didn't look like the language you dictate in"
        case .notSaved: return "No mouth clip: it couldn't be saved"
        }
    }
}
