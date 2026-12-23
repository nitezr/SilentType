import Foundation

/// How well each voice model on this Mac heard you read the test sentences.
public struct VoiceScore: Codable, Sendable, Equatable {
    /// Fewer sentences than this say too little to show a score.
    public static let minimum = 10

    public struct Miss: Codable, Sendable, Equatable {
        public var sentence: String
        public var heard: String

        public init(sentence: String, heard: String) {
            self.sentence = sentence
            self.heard = heard
        }
    }

    public struct Model: Codable, Sendable, Equatable, Identifiable {
        /// The voice model's catalog id.
        public var id: String
        /// Words in the sentences you read.
        public var words: Int
        /// Words it got wrong, left out or added.
        public var wrong: Int
        public var misses: [Miss]

        public init(id: String, readings: [(sentence: String, heard: String)]) {
            self.id = id
            words = 0
            wrong = 0
            misses = []
            for r in readings {
                words += Learning.words(r.sentence).count
                let errors = Learning.wordErrors(reference: r.sentence, hypothesis: r.heard)
                wrong += errors
                if errors > 0 { misses.append(Miss(sentence: r.sentence, heard: r.heard)) }
            }
        }

        public var accuracy: Double { words == 0 ? 0 : max(0, 1 - Double(wrong) / Double(words)) }

        /// "97%". Never rounds up to 100% when something was wrong.
        public var percent: String {
            let rounded = Int((accuracy * 100).rounded())
            return "\(wrong > 0 ? min(99, rounded) : rounded)%"
        }
    }

    public var date: Date
    public var sentences: Int
    /// Fewest mistakes first.
    public var models: [Model]

    public init(date: Date, sentences: Int, models: [Model]) {
        self.date = date
        self.sentences = sentences
        self.models = models.enumerated().sorted { ($0.element.wrong, $0.offset) < ($1.element.wrong, $1.offset) }.map(\.element)
    }

    static var file: URL { Store.folder.appendingPathComponent("voice-score.json") }
    public static func load() -> VoiceScore? { Store.load(VoiceScore.self, from: file) }
    public func save() throws { try Store.save(self, to: Self.file) }

    /// The same sentences for everyone, so scores can be compared. They leave out numbers, and words
    /// spelled in more than one way, because a different spelling would count as a mistake.
    public static let testSentences = [
        "Good morning, I hope you had a relaxing weekend with your family.",
        "Could you send me the signed contract before our call on Thursday?",
        "The new design loads quickly, but the search button is hard to find.",
        "Let's invite the whole team to lunch after the product launch.",
        "I spoke with the customer, and she wants a refund for the broken lamp.",
        "Our flight to London was delayed because of heavy fog at the airport.",
        "Please update the password on the shared account and tell nobody else.",
        "He thought the last question was tougher than the rest of the exam.",
        "The kitchen smells wonderful, are you baking fresh bread again?",
        "If the server crashes tonight, restart it and check the error log.",
        "We should compare both suppliers before we sign anything with either.",
        "My daughter is learning to play the violin at school this year.",
        "Write a short summary of the report and highlight the biggest risks.",
        "The budget is tight, so let's pause the advertising until January.",
        "Turn left at the bridge, then walk straight until you reach the river.",
        "I would rather work from a quiet library than a crowded office.",
        "Thank you for your patience while we investigate the payment problem.",
        "Which screenshots should I attach to the message for the developers?",
        "The children were thrilled when the snow finally covered the garden.",
        "Remember to charge your laptop and pack the small umbrella.",
    ]
}
