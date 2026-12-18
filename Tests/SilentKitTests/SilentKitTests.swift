import XCTest
@testable import SilentKit

final class VocabularyTests: XCTestCase {
    func testFixesAndCasing() {
        let v = Vocabulary(words: ["GitHub"], replacements: [.init(heard: "pria", write: "Priya")])
        XCTAssertEqual(v.apply(to: "ask pria about github"), "ask Priya about GitHub")
    }

    func testLookAlikeCatchesLipConfusions() {
        let v = Vocabulary(words: ["GitHub", "Kubernetes"])
        XCTAssertEqual(v.apply(to: "push the changes to get hub", lips: true), "push the changes to GitHub")
        XCTAssertEqual(v.apply(to: "deploy it on cooper netties", lips: true), "deploy it on Kubernetes")
    }

    func testLookAlikeLeavesOrdinaryWordsAlone() {
        let v = Vocabulary(words: ["GitHub"])
        XCTAssertEqual(v.apply(to: "see you at the meeting", lips: true), "see you at the meeting")
    }

    func testBulkImport() {
        var v = Vocabulary()
        let counts = v.importText("""
        # team
        Priya, Arjun
        Kubernetes
        pria -> Priya
        silent tie → SilentType
        """)
        XCTAssertEqual(counts.words, 3)
        XCTAssertEqual(counts.fixes, 2)
        XCTAssertEqual(v.allTerms, ["Priya", "Arjun", "Kubernetes", "SilentType"])
    }

    func testAddSkipsDuplicates() {
        var v = Vocabulary(words: ["GitHub"])
        XCTAssertEqual(v.add(words: ["github", "Figma", " "]), ["Figma"])
    }
}

final class SettingsTests: XCTestCase {
    func testSetByName() {
        var s = Settings()
        XCTAssertNil(s.set("cleanup", to: "ollama"))
        XCTAssertNil(s.set("showPreview", to: "false"))
        XCTAssertEqual(s.cleanup, .ollama)
        XCTAssertFalse(s.showPreview)
        XCTAssertNotNil(s.set("cleanup", to: "gpt"))
        XCTAssertNotNil(s.set("ollamaURL", to: "https://example.com"), "cleanup must stay on this Mac")
        XCTAssertNil(s.set("ollamaURL", to: "http://127.0.0.1:11434"))
    }

    func testDecodesOldFilesWithMissingKeys() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"cleanup":"claude","claudeModel":"x"}"#.utf8))
        XCTAssertEqual(s.cleanup, .appleIntelligence)
        XCTAssertEqual(s.voiceModel, "parakeet-tdt-v3")
        XCTAssertEqual(s.dictationKey, .rightOption)
    }
}

final class CleanupTests: XCTestCase {
    func testRulesCapitaliseAndPunctuate() {
        XCTAssertEqual(RulesCleanup.format("see you at the meeting"), "See you at the meeting.")
    }

    func testCasualDropsFinalStopAndCodeIsVerbatim() {
        XCTAssertEqual(RulesCleanup.format("um see you soon", style: .casual), "See you soon")
        XCTAssertEqual(RulesCleanup.format("git status", style: .code), "git status")
    }

    func testTidyStripsQuotesAndLabels() {
        XCTAssertEqual(CleanupPrompt.tidy("\"Send me the deck.\""), "Send me the deck.")
    }
}

final class LearningTests: XCTestCase {
    func testWordAccuracy() {
        XCTAssertEqual(Learning.wordAccuracy(reference: "send me the deck", hypothesis: "send me the deck"), 1, accuracy: 0.001)
        XCTAssertEqual(Learning.wordAccuracy(reference: "send me the deck", hypothesis: "tend me the neck"), 0.5, accuracy: 0.001)
    }

    func testLearnsAFixFromACorrection() {
        var v = Vocabulary()
        XCTAssertTrue(v.learn(from: "ask pria about it", corrected: "ask Priya about it"))
        XCTAssertEqual(v.apply(to: "ask pria"), "ask Priya")
    }
}

final class FormattingTests: XCTestCase {
    func testSpokenCommands() {
        XCTAssertEqual(SpokenFormatting.apply("Hi team, new line thanks for today."), "Hi team,\nThanks for today.")
        XCTAssertEqual(SpokenFormatting.apply("First point. New paragraph. second point."), "First point.\n\nSecond point.")
        XCTAssertEqual(SpokenFormatting.apply("Shopping bullet point milk bullet point eggs"), "Shopping\n• Milk\n• Eggs")
        XCTAssertEqual(SpokenFormatting.apply("Nothing to change here."), "Nothing to change here.")
    }
}
