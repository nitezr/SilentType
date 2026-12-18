import XCTest
@testable import SilentKit

final class VocabularyTests: XCTestCase {
    func testFixesAndCasing() {
        let v = Vocabulary(words: ["GitHub"], replacements: [.init(heard: "pria", write: "Priya")])
        XCTAssertEqual(v.apply(to: "ask pria about github"), "ask Priya about GitHub")
    }

    func testLookAlikeCatchesLipConfusions() {
        let v = Vocabulary(words: ["GitHub", "Kubernetes"])
        XCTAssertEqual(v.apply(to: "push the changes to get hub"), "push the changes to GitHub")
        XCTAssertEqual(v.apply(to: "deploy it on cooper netties"), "deploy it on Kubernetes")
    }

    func testLookAlikeLeavesOrdinaryWordsAlone() {
        let v = Vocabulary(words: ["GitHub"])
        XCTAssertEqual(v.apply(to: "see you at the meeting"), "see you at the meeting")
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
    }

    func testDecodesOldFilesWithMissingKeys() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"cleanup":"claude"}"#.utf8))
        XCTAssertEqual(s.cleanup, .claude)
        XCTAssertEqual(s.dictationKey, .rightOption)
    }
}

final class CleanupTests: XCTestCase {
    func testRulesCapitaliseAndPunctuate() {
        XCTAssertEqual(RulesCleanup.format("see you at the meeting"), "See you at the meeting.")
    }

    func testTidyStripsQuotesAndLabels() {
        XCTAssertEqual(CleanupPrompt.tidy("\"Send me the deck.\""), "Send me the deck.")
    }
}
