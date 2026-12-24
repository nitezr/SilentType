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
        XCTAssertEqual(Vocabulary(words: ["Ankita"]).apply(to: "I don't know", lips: true), "I don't know")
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
        XCTAssertEqual(s.voiceModel, "apple-speech")
        XCTAssertEqual(s.dictationKey, .rightOption)
    }

    func testKeyModeDefaultsToBothAndCanBeSet() throws {
        // Older files stored shortcutMode "hold" while both always worked: they keep both.
        var s = try JSONDecoder().decode(Settings.self, from: Data(#"{"shortcutMode":"hold"}"#.utf8))
        XCTAssertEqual(s.keyMode, .both)
        XCTAssertNil(s.set("keyMode", to: "tap"))
        XCTAssertEqual(s.keyMode, .tap)
        XCTAssertNotNil(s.set("keyMode", to: "press"))
    }

    func testWhisperModeBecomesVoice() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"inputMode":"hybrid","learnLips":true}"#.utf8))
        XCTAssertEqual(s.inputMode, .voice)
        XCTAssertFalse(s.silentLab)
        XCTAssertTrue(s.learnLips, "lip learning carries on")
    }

    func testSilentModeIsAnExperimentYouTurnOn() throws {
        var s = Settings()
        XCTAssertFalse(s.silentLab)
        XCTAssertNil(s.set("inputMode", to: "silent"))
        XCTAssertTrue(s.silentLab, "choosing Silent turns the experiment on")
        XCTAssertNil(s.set("silentLab", to: "false"))
        XCTAssertEqual(s.inputMode, .voice, "turning it off goes back to Voice")
        // Someone who already used Silent keeps it.
        let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"inputMode":"silent"}"#.utf8))
        XCTAssertTrue(old.silentLab)
        XCTAssertEqual(old.inputMode, .silent)
    }
}

final class CleanupTests: XCTestCase {
    private struct Fake: CleanupService {
        let name = "Other"
        func clean(_ request: CleanupRequest) async throws -> String { "" }
    }

    func testPromptsS1CantFollowGoToAnotherEngineFirst() throws {
        var settings = Settings()
        settings.ollamaModel = "s1-mini"
        let engines: [CleanupService] = [try XCTUnwrap(OllamaCleanup(settings: settings)), Fake()]
        let concise = try XCTUnwrap(PromptPreset.builtIn.first { $0.id == "concise" }).instruction
        XCTAssertEqual(Cleanup.order(engines, prompt: concise).first?.name, "Other")
        for prompt in [nil, "", PromptPreset.builtIn[0].instruction] {
            XCTAssertTrue(Cleanup.isS1(Cleanup.order(engines, prompt: prompt)[0]))
        }
    }

    func testPromptsMayChangeTheLength() {
        let said = "So I was thinking that maybe we could possibly move the review to Friday because Monday is really quite busy for everyone"
        var r = CleanupRequest(source: .speech, candidates: [said], words: [])
        XCTAssertFalse(Cleanup.sane("Move the review to Friday.", for: r))
        r.extra = "Make it shorter and clearer. Keep every fact and request."
        XCTAssertTrue(Cleanup.sane("Move the review to Friday.", for: r))
    }

    func testCloudRequestsCarryNothingFromTheScreen() {
        let screen = ScreenSnapshot(appName: "Mail", windowTitle: "Salary Review", textBefore: "Dear Priyanka", selectedText: "secret")
        let r = CleanupRequest(source: .speech, candidates: ["hello"], words: ["Figma"], screen: screen).withoutScreen
        let sent = CleanupPrompt.system(r) + CleanupPrompt.user(r)
        XCTAssertTrue(sent.contains("Figma"))
        for private_ in ["Mail", "Salary", "Priyanka", "secret"] { XCTAssertFalse(CleanupPrompt.user(r).contains(private_)) }
        XCTAssertFalse(sent.contains("secret"))
    }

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


final class FillerTests: XCTestCase {
    func testRemovesFillers() {
        XCTAssertEqual(Fillers.remove("Um, so can you uh send me the deck?"), "So can you send me the deck?")
        XCTAssertEqual(Fillers.remove("I think, you know, it works."), "I think, it works.")
        XCTAssertEqual(Fillers.remove("Hmm let me check the umbrella stand"), "Let me check the umbrella stand")
        XCTAssertEqual(Fillers.remove("Summer error"), "Summer error")
    }

    func testPromptForApp() {
        var s = Settings()
        XCTAssertNil(s.prompt(for: "com.apple.mail"))
        s.defaultPrompt = "concise"
        XCTAssertEqual(s.prompt(for: "com.apple.mail")?.id, "concise")
        s.appPrompts["com.apple.mail"] = "email"
        XCTAssertEqual(s.prompt(for: "com.apple.mail")?.id, "email")
        s.appPrompts["com.tinyspeck.slackmacgap"] = "none"
        XCTAssertNil(s.prompt(for: "com.tinyspeck.slackmacgap"))
    }
}


final class S1MiniTests: XCTestCase {
    func testControlLine() {
        var r = CleanupRequest(source: .speech, candidates: ["so um hi"], words: [], style: .formal)
        XCTAssertEqual(S1Mini.controlLine(r), "[Styling: formal] [Structure: prose] [Context: general]")
        r.style = .standard; r.extra = "Write it as bullet points"
        XCTAssertEqual(S1Mini.controlLine(r), "[Styling: semi-formal] [Structure: lists] [Context: general]")
        XCTAssertEqual(S1Mini.messages(r)[1]["content"], "[Styling: semi-formal] [Structure: lists] [Context: general]\nso um hi")
        XCTAssertEqual(S1Mini.installed(in: ["qwen3:4b", "hf.co/superwhisper/s1-mini-GGUF:Q4_K_M"]), "hf.co/superwhisper/s1-mini-GGUF:Q4_K_M")
    }
}

final class PromptEngineTests: XCTestCase {
    func testPresetOverridesEngine() {
        let base = Settings()
        let p = PromptPreset(name: "x", instruction: "y", engine: .anthropic, model: "claude-opus-5-5")
        let s = p.applied(to: base)
        XCTAssertEqual(s.cleanup, .anthropic)
        XCTAssertEqual(s.anthropicModel, "claude-opus-5-5")
        XCTAssertEqual(PromptPreset(name: "x", instruction: "y").applied(to: base).cleanup, base.cleanup)
    }
}

final class PromptKeyTests: XCTestCase {
    func testSingleKeys() throws {
        let rightCommand = try XCTUnwrap(KeyCombo.single(54))
        XCTAssertEqual(rightCommand.label, "Right ⌘")
        XCTAssertTrue(rightCommand.isSingleKey)
        XCTAssertFalse(KeyCombo(keyCode: 18, modifiers: KeyCombo.option, key: "1").isSingleKey)
        XCTAssertNil(KeyCombo.singleKeyRefusal(54))
        XCTAssertNotNil(KeyCombo.singleKeyRefusal(55))   // Left ⌘ is in most shortcuts
        XCTAssertNil(KeyCombo.single(0))                 // A types a letter
    }

    func testTheDictationKeyWins() {
        var s = Settings()
        let p = PromptPreset(name: "Email", instruction: "x", shortcut: KeyCombo.single(54))
        s.dictationKey = .rightOption
        XCTAssertFalse(s.keyClash(p))
        s.dictationKey = .rightCommand
        XCTAssertTrue(s.keyClash(p))
    }

    func testAPromptsOwnAIGetsLongerToAnswer() {
        let s = Settings()
        XCTAssertGreaterThan(PromptPreset(name: "x", instruction: "y", engine: .ollama).applied(to: s).cleanupDeadline, s.cleanupDeadline)
        XCTAssertEqual(PromptPreset(name: "x", instruction: "y").applied(to: s).cleanupDeadline, s.cleanupDeadline)
    }

    func testCloudPromptsCountAsInUse() {
        var s = Settings()
        XCTAssertEqual(s.cleanupEnginesInUse, [.appleIntelligence])
        s.prompts.append(PromptPreset(name: "x", instruction: "y", engine: .anthropic))
        XCTAssertTrue(s.cleanupEnginesInUse.contains(.anthropic))
    }
}

final class ModeAppsTests: XCTestCase {
    func testStarterStylesOnlyBeforeListIsEdited() {
        var s = Settings()
        XCTAssertEqual(OutputRules.style(for: "com.tinyspeck.slackmacgap", settings: s), .casual)
        s.modeApps = []
        XCTAssertEqual(OutputRules.style(for: "com.tinyspeck.slackmacgap", settings: s), .standard)
        s.appStyles["com.tinyspeck.slackmacgap"] = .formal
        XCTAssertEqual(OutputRules.style(for: "com.tinyspeck.slackmacgap", settings: s), .formal)
    }

    func testModeAppsStarterList() {
        let s = Settings()
        let list = OutputRules.modeApps(settings: s) { $0 == "com.apple.mail" || $0 == "com.apple.Terminal" }
        XCTAssertEqual(Set(list), ["com.apple.mail", "com.apple.Terminal"])
    }

    func testKeyComboConflict() {
        let c = KeyCombo(keyCode: 49, modifiers: KeyCombo.command, key: "Space")
        XCTAssertEqual(KeyCombo.conflict(c, others: [:]), "macOS Spotlight")
        XCTAssertEqual(KeyCombo.pasteLastDefault.label, "⌥⇧V")
    }
}

final class DictationKeyTests: XCTestCase {
    func testCustomKeyRules() {
        XCTAssertNil(HoldKey.refusal(60))          // Right Shift
        XCTAssertNil(HoldKey.refusal(105))         // F13
        XCTAssertNotNil(HoldKey.refusal(0))        // A types a letter
        XCTAssertNotNil(HoldKey.refusal(53))       // Esc
        XCTAssertNotNil(HoldKey.refusal(49))       // Space
        XCTAssertNotNil(HoldKey.warning(56))       // Left Shift
        XCTAssertNotNil(HoldKey.warning(96))       // F5
        XCTAssertNil(HoldKey.warning(105))         // F13 is safe
    }

    func testLabelsAndCodes() {
        var s = Settings()
        s.dictationKey = .rightShift
        XCTAssertEqual(s.dictationKeyCode, 60)
        XCTAssertEqual(s.dictationKeyLabel, "Right Shift ⇧")
        s.dictationKey = .custom
        XCTAssertNil(s.dictationKeyCode)
        s.customKey = HoldKey(keyCode: 105, label: "F13")
        XCTAssertEqual(s.dictationKeyCode, 105)
        XCTAssertEqual(s.dictationKeyLabel, "F13")
        let data = try! JSONEncoder().encode(s)
        let back = try! JSONDecoder().decode(Settings.self, from: data)
        XCTAssertEqual(back.customKey, s.customKey)
        XCTAssertEqual(back.dictationKey, .custom)
    }
}

final class WordDiffTests: XCTestCase {
    func testMarksChangedWordsOnly() {
        let parts = WordDiff.compare("um lets meet at four tomorrow", "Let's meet at 4 tomorrow.")
        XCTAssertTrue(parts.contains(.same("meet at")))
        XCTAssertTrue(parts.contains(.removed("four")))
        XCTAssertTrue(parts.contains(.added("4")))
        XCTAssertTrue(parts.contains(.same("tomorrow.")))
    }

    func testIdenticalTextHasNoChanges() {
        XCTAssertEqual(WordDiff.compare("Hello there", "hello there."), [.same("hello there.")])
    }
}

final class CorrectionsTests: XCTestCase {
    func testFindsRespelledName() {
        let pasted = "Send it to pria tomorrow."
        let found = Corrections.find(pasted: pasted, fieldAfterPaste: "Hi. " + pasted, fieldNow: "Hi. Send it to Priya tomorrow.")
        XCTAssertEqual(found?.from, "pria")
        XCTAssertEqual(found?.to, "Priya")
        XCTAssertEqual(found?.corrected, "Send it to Priya tomorrow.")
    }

    func testIgnoresTypingAfterTheDictation() {
        let pasted = "Meet at four."
        XCTAssertNil(Corrections.find(pasted: pasted, fieldAfterPaste: pasted, fieldNow: pasted + " Bring the slides."))
    }

    func testIgnoresRewrites() {
        let pasted = "Let's meet on Monday."
        XCTAssertNil(Corrections.find(pasted: pasted, fieldAfterPaste: pasted, fieldNow: "Let's meet on the weekend."))
    }

    func testCapitalisationCounts() {
        let pasted = "Push it to github."
        XCTAssertEqual(Corrections.find(pasted: pasted, fieldAfterPaste: pasted, fieldNow: "Push it to GitHub.")?.to, "GitHub")
    }

    func testIgnoresPunctuationAndInvisibleCharacters() {
        let pasted = "This is what we spent"
        for ending in [".", ".  ", ".\u{A0}\u{A0}", "\u{FFFC}", ".\u{FFFC} ", ". \u{E000}", ".\u{200B}", "\u{200B}", "\u{200D}", " \u{FEFF}", "😀", "?!", "\n"] {
            XCTAssertNil(Corrections.find(pasted: pasted, fieldAfterPaste: pasted, fieldNow: pasted + ending),
                         ending.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        }
        XCTAssertNil(Corrections.find(pasted: "I don't know", fieldAfterPaste: "I don't know", fieldNow: "I don’t know."))
        XCTAssertNil(Corrections.find(pasted: "well - fine", fieldAfterPaste: "well - fine", fieldNow: "well fine"))
    }

    func testRealFixSurvivesInvisibleCharacters() {
        let pasted = "Send it to pria"
        let found = Corrections.find(pasted: pasted, fieldAfterPaste: pasted, fieldNow: "Send it to Priya.\u{FFFC} ")
        XCTAssertEqual(found?.to, "Priya")
        XCTAssertEqual(found?.corrected, "Send it to Priya.")
        XCTAssertEqual(Corrections.find(pasted: "open notepad", fieldAfterPaste: "open notepad", fieldNow: "open Notepad++")?.to, "Notepad++")
        XCTAssertEqual(Corrections.find(pasted: "use node js here", fieldAfterPaste: "use node js here", fieldNow: "use Node.js here")?.to, "Node.js")
    }

    /// The chat box moved from one chat's placeholder to the next: "Message Sam |Nova| BD" →
    /// "Message Sara |Sama| OM". Nothing SilentType typed was edited.
    func testIgnoresSentMessagesAndOtherChats() {
        let pasted = "See you there tomorrow"
        for now in ["", "\n", "Message Sam |Nova| BD", "Message Sara |Sama| OM", "Another draft"] {
            XCTAssertEqual(Corrections.state(pasted: pasted, fieldAfterPaste: pasted, fieldNow: now), .gone, now)
            XCTAssertNil(Corrections.find(pasted: pasted, fieldAfterPaste: pasted, fieldNow: now), now)
        }
        let a = "Message Sam |Nova| BD"
        XCTAssertNil(Corrections.find(pasted: a, fieldAfterPaste: a, fieldNow: "Message Sara |Sama| OM"))
    }

    func testStateFollowsTheDictation() {
        func state(_ now: String) -> Corrections.State {
            Corrections.state(pasted: "Send it to pria", fieldAfterPaste: "Send it to pria", fieldNow: now)
        }
        XCTAssertEqual(state("Send it to pria.\u{FFFC} "), .same)
        XCTAssertEqual(state("Send it to pri"), .edited)
        XCTAssertEqual(state("Send it to "), .edited)
        XCTAssertEqual(state("Call Priya"), .gone)
    }

    func testOnlyOneWordCounts() {
        func find(_ a: String, _ b: String) -> Corrections.Found? { Corrections.find(pasted: a, fieldAfterPaste: a, fieldNow: b) }
        XCTAssertNil(find("ask sam nova today", "ask sara sama today"))
        XCTAssertNil(find("pria", "Priya"))   // nothing left around it to tell an edit from a new text
        XCTAssertEqual(find("open silent type now", "open SilentType now")?.to, "SilentType")
        XCTAssertEqual(find("ask pree ya today", "ask Priya today")?.to, "Priya")
    }

    func testOrdinaryWordsAreNotVocabulary() {
        func find(_ a: String, _ b: String) -> Corrections.Found? {
            Corrections.find(pasted: a, fieldAfterPaste: a, fieldNow: b, isOrdinaryWord: { ["there", "meet", "github", "nitesh"].contains($0) })
        }
        XCTAssertNil(find("put it their please", "put it there please"))
        XCTAssertNil(find("then meet me", "then Meet me"))
        XCTAssertEqual(find("push to github now", "push to GitHub now")?.to, "GitHub")
        XCTAssertEqual(find("ask pria now", "ask Priya now")?.to, "Priya")
        XCTAssertEqual(find("ask Nitish now", "ask Nitesh now")?.to, "Nitesh")
    }
}

final class LanguageTests: XCTestCase {
    func testEnglishByDefaultAndOlderFilesStayEnglish() throws {
        XCTAssertEqual(Settings().languages, ["en-US"])
        let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"voiceModel":"parakeet-ultra"}"#.utf8))
        XCTAssertEqual(old.languages, ["en-US"])
        XCTAssertNil(old.secondLanguage)
    }

    func testAtMostTwoKnownLanguages() {
        XCTAssertEqual(Languages.normalised(["hi-IN", "hi-IN", "xx", "en-US", "fr-FR"]), ["hi-IN", "en-US"])
        XCTAssertEqual(Languages.normalised([]), ["en-US"])
        var s = Settings()
        XCTAssertNil(s.set("languages", to: "English (US), Hindi"))
        XCTAssertEqual(s.languages, ["en-US", "hi-IN"])
        XCTAssertNotNil(s.set("languages", to: "en-US, hi-IN, fr-FR"))
        XCTAssertNotNil(s.set("languages", to: "klingon"))
        XCTAssertEqual(s.languages, ["en-US", "hi-IN"])
    }

    func testLanguageOrder() {
        var s = Settings()
        s.languages = ["en-US", "hi-IN"]
        s.appLanguages["net.whatsapp.WhatsApp"] = "hi-IN"
        let english = PromptPreset(name: "Email", instruction: "x", language: "en-US")
        XCTAssertEqual(s.language(for: "com.apple.mail"), "en-US")
        XCTAssertEqual(s.language(for: "net.whatsapp.WhatsApp"), "hi-IN")
        XCTAssertEqual(s.language(for: "net.whatsapp.WhatsApp", prompt: english), "en-US")
        XCTAssertEqual(s.language(for: nil, prompt: english, forced: "hi-IN"), "hi-IN")
        // A language you removed falls back to the main one.
        s.languages = ["en-US"]
        XCTAssertEqual(s.language(for: "net.whatsapp.WhatsApp"), "en-US")
    }

    func testVoiceCoverageAndLips() {
        XCTAssertEqual(Languages.voiceModel("parakeet-ultra", covers: "fr-FR"), true)
        XCTAssertEqual(Languages.voiceModel("parakeet-ultra", covers: "hi-IN"), false)
        XCTAssertNil(Languages.voiceModel("apple-speech", covers: "hi-IN"))
        XCTAssertTrue(Languages.lipsRead("en-IN"))
        XCTAssertFalse(Languages.lipsRead("hi-IN"))
    }

    func testPromptShortcutsJoinClashCheck() {
        var s = Settings()
        let combo = KeyCombo(keyCode: 4, modifiers: KeyCombo.option | KeyCombo.shift, key: "H")
        s.prompts.append(PromptPreset(name: "Hindi chat", instruction: "x", language: "hi-IN", shortcut: combo))
        XCTAssertEqual(KeyCombo.conflict(combo, others: s.namedShortcuts), "SilentType's \u{201C}Hindi chat\u{201D} prompt shortcut")
    }

    func testCleanupKeepsTheLanguage() {
        let hindi = CleanupRequest(source: .speech, candidates: ["नमस्ते"], words: [], language: "hi-IN")
        XCTAssertTrue(CleanupPrompt.system(hindi).contains("Never translate"))
        let english = CleanupRequest(source: .speech, candidates: ["hello"], words: [], language: "en-US")
        XCTAssertFalse(CleanupPrompt.system(english).contains("Never translate"))
    }

    private func clip(_ day: Double) -> LipClip {
        LipClip(id: "\(day)", date: Date(timeIntervalSince1970: day * 86_400), frameCount: 50, label: "hi", silent: false)
    }

    func testReplacingATunedModelIsRecordedOnce() {
        var state = LearningState()
        let first = PersonalTraining(before: 0.2, after: 0.3, train: 42, test: 14)
        XCTAssertTrue(state.note(first, installed: true))
        XCTAssertEqual(state.lastTrainedClipCount, 56)
        XCTAssertFalse(state.note(first, installed: true))
        let second = PersonalTraining(before: 0.25, after: 0.4, train: 90, test: 89, total: 92,
                                      trainedThrough: Date(timeIntervalSince1970: 3 * 86_400), version: "b")
        XCTAssertTrue(state.note(second, installed: true))
        XCTAssertFalse(state.note(second, installed: true))
        XCTAssertEqual(state.history.map(\.wordAccuracy), [0.3, 0.4])
        XCTAssertEqual(state.lastTrainedClipCount, 92)
        XCTAssertEqual(state.unseen([clip(2), clip(3), clip(4)].filter { !$0.heldOut || $0.date > state.trainedThrough! }).map(\.id), ["4.0"])
        XCTAssertTrue(state.note(nil, installed: false))
        XCTAssertEqual(state.unseen([clip(2), clip(3), clip(4)]).count, 3)
    }

    func testOldLearningFileStillLoads() throws {
        let old = #"{"adapterInstalled":true,"history":[{"adapter":true,"clips":56,"date":"2026-12-19T12:40:08Z","wordAccuracy":0.33}],"lastTrainedClipCount":2}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(LearningState.self, from: Data(old.utf8))
        XCTAssertEqual(state.unseen([clip(1), clip(2), clip(3)]).count, 1)
        XCTAssertNil(state.latest?.tested)
    }
}

final class PracticeTests: XCTestCase {
    func testOnlyWholeSentencesAreTakenFromDictations() {
        let said = "I looked at the new design this morning and it feels much better than before, but the settings page still has too much text and we should make it shorter. Can you send me the file? And then we can look at it. Maybe we could try the"
        XCTAssertEqual(PracticeBuilder.sentences(said), ["Can you send me the file?"])
    }

    func testLeavesOutWhatTheLipModelCantLearn() {
        for bad in ["The invoice is for 4500 rupees in total.", "Open github.com and check the page.",
                    "Too short.", "no no no no no no no no", "I said that that one is fine.", "मुझे कल सुबह फोन करना है", "Wir treffen uns morgen fr\u{FC}h im B\u{FC}ro."] {
            XCTAssertEqual(PracticeBuilder.sentences(bad), [], bad)
        }
    }

    func testVocabularyIsOnlyReadInYourOwnSentences() {
        let said = ["Please ask Priya about the new office.", "The Parakeet model is much faster today.", "We can talk about this tomorrow morning."]
        let terms = ["Priya", "Parakeet", "Palghar", "v2.0"]
        let first = PracticeBuilder.lines(count: 2, dictations: said, terms: terms)
        XCTAssertEqual(first.filter { $0.source == .dictation }.map(\.text), [said[0]])
        let next = PracticeBuilder.lines(count: 2, dictations: said, terms: terms, practised: [said[0]])
        XCTAssertEqual(next.filter { $0.source == .dictation }.map(\.text), [said[1]])
        let all = PracticeBuilder.lines(count: 60, dictations: said, terms: terms)
        XCTAssertFalse(all.contains { $0.text.contains("Palghar") }, "no made-up sentence around a word")
    }

    func testWrittenPassagesComeFirstAndInOrder() {
        let written = ["I'm heading to Jaipur this weekend.", "Can you look after the dog?"].map { PracticeLine(text: $0, source: .written) }
        let lines = PracticeBuilder.lines(count: 20, written: written, dictations: ["Please ask Priya about the new office."], terms: [])
        XCTAssertEqual(Array(lines.prefix(2)), written)
        XCTAssertEqual(lines.count, 20)
        XCTAssertTrue(lines.dropFirst(2).allSatisfy { $0.source == .everyday })
    }

    func testWriterReadsAnswersAndSkipsBadOnes() async {
        let good = "I\u{2019}m heading to Jaipur on Friday.  \nCan you look after the dog\nHe\u{2019}s easy to walk in the morning.\nBut he barks at every single cyclist."
        XCTAssertEqual(PracticeWriter.sentences(in: good), ["I'm heading to Jaipur on Friday.", "Can you look after the dog.",
                                                            "He's easy to walk in the morning.", "But he barks at every single cyclist."])
        let once = await PracticeWriter { _, _ in good }.lines(count: 20, dictations: [], terms: [])
        XCTAssertEqual(once.count, 4, "the same passage isn't used twice")
        let none = await PracticeWriter { _, _ in "Sorry, I can't help." }.lines(count: 20, dictations: [], terms: [])
        XCTAssertEqual(none, [])
    }

    func testWriterUsesWordsWhereYouSaidThem() {
        let said = ["I'm going to Jaipur with my parents next weekend, so please move the review.",
                    "The kitchen light is broken again and nobody has called the electrician yet."]
        let subjects = PracticeWriter.subjects(dictations: said, terms: ["Palghar", "Jaipur"], practised: [])
        XCTAssertEqual(subjects[0], .init(about: said[0], dictated: true, words: ["Jaipur"]))
        XCTAssertFalse(subjects[1].dictated, "everyday topics take turns with dictations")
        XCTAssertEqual(subjects[2], .init(about: said[1], dictated: true))
        XCTAssertGreaterThan(PracticeWriter.subjects(dictations: [], terms: [], practised: []).count, 15, "enough for a set of 60 on day one")
    }

    func testOnlyWordsTheModelKnowsAreOffered() {
        let terms = ["Ankita", "Jaipur", "Todoist", "Faym"]
        let known = PracticeWriter.known(in: "ankita = person\nJaipur = place\nTodoist = app\nFaym = unsure\nMaria = person", terms: terms)
        XCTAssertEqual(known, .init(people: ["Ankita"], places: ["Jaipur"], apps: ["Todoist"]))
        XCTAssertEqual(PracticeWriter.unsaid(terms + ["vasooli", "Shah", "Priya Shah"], dictations: ["Please ask Ankita."], practised: [], owner: "Priya"), ["Jaipur", "Todoist", "Faym"])
        let requests = PracticeWriter.subjects(dictations: [], terms: terms, practised: [], known: known).map(\.request)
        XCTAssertTrue(requests[0].contains("Ankita") && requests[0].contains("Jaipur"))
        XCTAssertTrue(requests[1].contains("Todoist"))
        XCTAssertFalse(requests.contains { $0.contains("Faym") })
    }

    func testFillsTheSetAndNeverRepeatsWithinIt() {
        let said = ["Please review the pull request before lunch today.", "please review the pull request before lunch today."]
        let practised = PracticeBuilder.everyday + ["Please review the pull request before lunch today."]
        let lines = PracticeBuilder.lines(count: 20, dictations: said, terms: [], practised: practised)
        XCTAssertEqual(lines.count, 20)
        XCTAssertEqual(Set(lines.map { PracticeBuilder.key($0.text) }).count, 20)
    }

    func testSomeoneNewGetsAFullSet() {
        for s in PracticeBuilder.everyday { XCTAssertTrue(PracticeBuilder.suitable(s), s) }
        let lines = PracticeBuilder.lines(count: 60, dictations: [], terms: [])
        XCTAssertEqual(Set(lines.map(\.text)).count, 60)
    }

    func testOlderClipsStillLoad() throws {
        let old = #"{"id":"a","date":"2026-12-19T06:00:00Z","frameCount":50,"label":"Hello there","silent":false}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        XCTAssertNil(try d.decode(LipClip.self, from: Data(old.utf8)).practice)
    }

    func testTuningNeverLearnsFromTestSentences() {
        var clips = (0..<200).map { i in
            LipClip(id: UUID().uuidString, date: Date(timeIntervalSince1970: Double(i)), frameCount: 50, label: "sentence \(i % 60)", silent: false)
        }
        clips += (0..<60).map { i in
            var c = LipClip(id: UUID().uuidString, date: Date(), frameCount: 50, label: "Sentence \(i).", silent: false)
            c.practice = true
            return c
        }
        let plan = TuningPlan(clips: clips)
        XCTAssertTrue((20...80).contains(plan.test.count), "about a quarter is set aside")
        XCTAssertTrue(plan.test.allSatisfy { $0.practice != true })
        let asked = Set(plan.test.map { Learning.words($0.label) })
        XCTAssertTrue(plan.train.allSatisfy { !asked.contains(Learning.words($0.label)) })
        XCTAssertFalse(TuningPlan(clips: Array(clips.prefix(6))).ready)
    }

    func testDailyTuningWaitsForTheRightMoment() {
        let now = Date(timeIntervalSince1970: 1_000_000), hour: TimeInterval = 3600
        func clips(_ count: Int, at date: Date) -> [LipClip] {
            (0..<count).map { LipClip(id: UUID().uuidString, date: date, frameCount: 50, label: "sentence number \($0)", silent: false) }
        }
        let saved = clips(80, at: now - 2 * hour)
        func status(_ state: LearningState = LearningState(), _ clips: [LipClip]? = nil, on: Bool = true, power: Bool = true,
                    used: Date? = now - hour) -> AutoTuning.Status {
            AutoTuning.status(enabled: on, state: state, clips: { clips ?? saved }, pluggedIn: power, lastUsed: used, now: now)
        }
        func tuned(_ finished: Date?, started: Date?) -> LearningState {
            var s = LearningState()
            s.tuningStarted = started
            s.lastTuning = finished.map { TuningResult(date: $0, learnedFrom: 60, sentences: 20, general: 0.3, tuned: 0.4) }
            return s
        }
        XCTAssertEqual(status(), .ready)
        XCTAssertEqual(status(on: false), .off)
        XCTAssertEqual(status(power: false), .needsPower)
        XCTAssertEqual(status(used: nil), .inUse)
        XCTAssertEqual(status(used: now - 60), .inUse)
        XCTAssertEqual(status(LearningState(), clips(4, at: now)), .needsDictations)
        // Once a day, counting stopped and failed runs, and runs from before the start was recorded.
        XCTAssertEqual(status(tuned(nil, started: now - hour)), .waiting(until: now + 23 * hour))
        XCTAssertEqual(status(tuned(now - hour, started: nil)), .waiting(until: now + 23 * hour))
        XCTAssertEqual(status(tuned(nil, started: now - 25 * hour)), .ready)
        XCTAssertEqual(status(tuned(nil, started: now + 90 * hour)), .ready, "a wrong clock doesn't block it")
        // Only when there's something new, including clips saved while the last one ran.
        let old = clips(80, at: now - 30 * hour)
        XCTAssertEqual(status(tuned(now - 25 * hour, started: now - 25.1 * hour)), .ready)
        XCTAssertEqual(status(tuned(now - 25 * hour, started: now - 25.1 * hour), old), .nothingNew)
        XCTAssertEqual(status(tuned(now - 29 * hour, started: now - 31 * hour), old), .ready)
    }

    func testOnlyABetterTunedModelIsKept() {
        func kept(_ general: Double, _ tuned: Double, _ previous: Double? = nil, _ same: Double? = nil) -> Bool {
            TuningResult(date: Date(), learnedFrom: 60, sentences: 20, general: general, tuned: tuned, previous: previous, tunedOnSame: same).kept
        }
        XCTAssertTrue(kept(0.3, 0.4))
        XCTAssertFalse(kept(0.3, 0.3))
        XCTAssertFalse(kept(0.3, 0.4, 0.45, 0.4))
        XCTAssertTrue(kept(0.3, 0.4, 0.4, 0.4))
    }
}

final class SilentReadingTests: XCTestCase {
    private func clip(_ i: Int, silent: Bool, practice: Bool, label: String? = nil) -> LipClip {
        LipClip(id: UUID().uuidString, date: Date(timeIntervalSince1970: Double(i)), frameCount: 50, label: label ?? "sentence \(i)",
                silent: silent, practice: practice ? true : nil)
    }

    func testSilentReadingsAreLearnedFromAndScoredApart() {
        let clips = (0..<100).map { clip($0, silent: false, practice: false) }
            + (100..<200).map { clip($0, silent: true, practice: true) }
            + (200..<300).map { clip($0, silent: false, practice: true) }
        let plan = TuningPlan(clips: clips)
        XCTAssertTrue(plan.test.allSatisfy { !$0.silent && $0.practice != true })
        XCTAssertTrue((8...45).contains(plan.silentTest.count), "about a quarter is set aside")
        XCTAssertTrue(plan.silentTest.allSatisfy(\.silent))
        XCTAssertTrue(plan.train.contains(where: \.silent))
        XCTAssertTrue(Set(plan.train.map(\.id)).isDisjoint(with: (plan.test + plan.silentTest).map(\.id)))
    }

    func testASentenceSetAsideInSilenceIsNotLearnedAloud() throws {
        var aside = clip(1, silent: true, practice: true, label: "Call me back.")
        while !aside.heldOut { aside.id = UUID().uuidString }
        let plan = TuningPlan(clips: [aside, clip(2, silent: false, practice: true, label: "call me back")])
        XCTAssertEqual(plan.silentTest.count, 1)
        XCTAssertTrue(plan.train.isEmpty)
    }

    func testAModelThatReadsSilenceWorseIsNotKept() {
        func kept(_ general: Double, _ tuned: Double, _ previous: Double? = nil) -> Bool {
            TuningResult(date: Date(), learnedFrom: 60, sentences: 20, general: 0.3, tuned: 0.4,
                         silent: .init(sentences: 6, general: general, tuned: tuned, previous: previous)).kept
        }
        XCTAssertTrue(kept(0.2, 0.3))
        XCTAssertTrue(kept(0.2, 0.2))
        XCTAssertFalse(kept(0.2, 0.1))
        XCTAssertFalse(kept(0.2, 0.3, 0.35))
    }

    func testAFewSilentReadingsGiveNoScore() {
        var state = LearningState()
        state.silentCheck = SilentCheck(date: Date(), wordAccuracy: 0.04, tested: SilentCheck.minimum - 1)
        XCTAssertNil(state.silentScore)
        XCTAssertNil(state.silentAccuracy)
        state.silentCheck = SilentCheck(date: Date(), wordAccuracy: 0.17, tested: SilentCheck.minimum)
        XCTAssertEqual(state.silentScore?.wordAccuracy, 0.17)
    }

    func testSaysWhyNoLipClipWasKept() throws {
        XCTAssertEqual(ClipSkip.video(hasFrames: false, faceShare: 1, heard: true), .noVideo)
        XCTAssertEqual(ClipSkip.video(hasFrames: true, faceShare: 0.6, heard: true), .faceNotSeen)
        XCTAssertEqual(ClipSkip.video(hasFrames: true, faceShare: 0.9, heard: false), .notHeard)
        XCTAssertNil(ClipSkip.video(hasFrames: true, faceShare: 0.61, heard: true))
        XCTAssertEqual(ClipSkip.words("", lipsRead: true), .wordsUnclear)
        XCTAssertEqual(ClipSkip.words("Myślę że to jest bardzo dobry pomysł na jutro", lipsRead: true), .otherLanguage)
        XCTAssertNil(ClipSkip.words("Myślę że to jest bardzo dobry pomysł na jutro", lipsRead: false))
        XCTAssertNil(ClipSkip.words("Please send me the report tomorrow", lipsRead: true))

        var record = Dictation(mode: "voice", raw: ["hi"], text: "Hi", engine: "", app: nil)
        record.clipSkipped = .faceNotSeen
        let data = try JSONEncoder().encode(record)
        XCTAssertEqual(try JSONDecoder().decode(Dictation.self, from: data).clipSkipped, .faceNotSeen)
        // A reason from a newer version doesn't lose the dictation.
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "faceNotSeen", with: "somethingNew")
        XCTAssertNil(try JSONDecoder().decode(Dictation.self, from: Data(newer.utf8)).clipSkipped)
    }

    func testANewModelReplacesTheSilentScore() {
        var state = LearningState()
        state.silentCheck = SilentCheck(date: Date(), wordAccuracy: 0.2, tested: 6)
        _ = state.note(PersonalTraining(before: 0.3, after: 0.4, train: 60, test: 20, version: "a", silentAfter: 0.35, silentTest: 8), installed: true)
        XCTAssertEqual(state.silentCheck?.wordAccuracy, 0.35)
        XCTAssertEqual(state.silentCheck?.tested, 8)
        _ = state.note(PersonalTraining(before: 0.3, after: 0.4, train: 60, test: 20, version: "b"), installed: true)
        XCTAssertNil(state.silentCheck)
    }
}

final class LipGuardTests: XCTestCase {
    func testKeepsRepairsThatLookTheSameOnTheLips() {
        XCTAssertTrue(LipGuard.supports("Send me the deck before the meeting.",
                                        guesses: ["tend me the neck before the beeting", "send me the deck before the meeting"]))
        XCTAssertTrue(LipGuard.supports("Push the changes to GitHub.", guesses: ["bush the chances to get hub", "push the changes to get up"]))
        XCTAssertTrue(LipGuard.supports("Can we meet at 4 tomorrow?", guesses: ["can we beat at four tomorrow"]))
        XCTAssertTrue(LipGuard.supports("Deploy it on Kubernetes.", guesses: ["deploy it on cooper netties"]))
        XCTAssertTrue(LipGuard.supports("OK.", guesses: ["okay"]))
    }

    func testRefusesSentencesNobodyMouthed() {
        let guesses = ["bush the chances to get hub", "push the changes to get up"]
        XCTAssertFalse(LipGuard.supports("I'm sorry, but I can't help with that request.", guesses: guesses))
        XCTAssertFalse(LipGuard.supports("The quarterly report shows strong revenue growth.", guesses: guesses))
        XCTAssertFalse(LipGuard.supports("Push the changes to GitHub, then open a pull request and ask the team for a review.", guesses: guesses))
        XCTAssertFalse(LipGuard.supports("Yes.", guesses: ["can you send the invoice to the client before friday"]))
    }

    func testASavedPromptMayRewordSilentText() {
        var request = CleanupRequest(source: .lips, candidates: ["can you send the invoice to the client before friday"], words: [])
        XCTAssertFalse(Cleanup.sane("Kindly share billing details soon, thanks everyone.", for: request))
        request.extra = "Make it formal"
        XCTAssertTrue(Cleanup.sane("Kindly share billing details soon, thanks everyone.", for: request))
        request.extra = nil
        request.screen = ScreenSnapshot(windowTitle: "Budget 2027")
        XCTAssertFalse(Cleanup.sane("Can you send the invoice to the client before Friday? Budget 2027", for: request))
    }
}

final class LabelCheckTests: XCTestCase {
    func testLateVideoOnlyLosesOpeningWords() {
        // You started speaking after the camera did, so nothing is missing.
        XCTAssertEqual(LabelCheck.seen("Can you check the new model?", rest: "can you check the new model"), "Can you check the new model?")
        // A second hearing that differs mid-sentence doesn't change the label.
        XCTAssertEqual(LabelCheck.seen("Let your team try again, the issue is fixed", rest: "let your team try again the tissue is fixed"), "Let your team try again, the issue is fixed")
        // Opening words the camera missed are left out.
        XCTAssertEqual(LabelCheck.seen("Please send me the deck before the meeting", rest: "me the deck before the meeting"), "me the deck before the meeting")
        XCTAssertNil(LabelCheck.seen("Supporter in the inner artif music", rest: "the health of the education union"))
        XCTAssertNil(LabelCheck.seen("Can you check this", rest: ""))
    }

    func testKeepsEnglish() {
        for label in ["This is not an issue.", "To test it, open models, then AI processing.", "Send the BAAT numbers to Priya tomorrow",
                      "Girl, they you'll see.", "Hello", "Yes please", "can we check if most of the Google Play replies are late"] {
            XCTAssertTrue(LabelCheck.trusted(label), label)
        }
    }

    #if canImport(NaturalLanguage)
    func testCatchesSpeechInTheWrongLanguage() {
        for text in ["Ken Juji acting jetzt zwei Freitag unter Ort.", "Den News hatte die Disney Black Friday afternoon.",
                     "Negolias nie prileg, nemaci na svemas."] {
            XCTAssertFalse(LabelCheck.matches(text, language: "en-IN"), text)
        }
        XCTAssertTrue(LabelCheck.matches("Vielen Dank für Ihre Aufmerksamkeit", language: "de-DE"))
        XCTAssertTrue(LabelCheck.matches("Baat and Wafa numbers", language: "en-IN", ignoring: ["Baat", "Wafa"]))
        XCTAssertTrue(LabelCheck.matches("Ask Priya and Nishu about Roorkee", language: "en-IN"))
    }

    func testLeavesOutOtherLanguages() {
        for label in ["Men og vejta på trolligheter om det hele.", "Jest nowy samochód na ulicy.", "Vielen Dank für Ihre Aufmerksamkeit"] {
            XCTAssertFalse(LabelCheck.trusted(label), label)
        }
    }
    #endif

    func testLeavesOutLabelsWithNoWords() {
        XCTAssertFalse(LabelCheck.trusted(" … "))
    }

    func testFixingOneWordKeepsTheRest() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        setenv("SILENTTYPE_HOME", home.path, 1)
        defer { unsetenv("SILENTTYPE_HOME"); try? FileManager.default.removeItem(at: home) }
        let frames = [UInt8](repeating: 0, count: 12 * 96 * 96)
        let clip = try XCTUnwrap(ClipStore.save(frames: frames, frameCount: 12, label: "um send pria the deck", silent: false, startsLate: true))
        ClipStore.fix("Pria", to: "Priya", in: clip.id)
        XCTAssertEqual(ClipStore.all().first?.label, "um send Priya the deck")
        ClipStore.relabel(clip.id, to: "Please send Priya the deck.")
        XCTAssertEqual(ClipStore.all().first?.label, "um send Priya the deck")
    }

    func testTheFaceIsSavedAndDeletedWithItsClip() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        setenv("SILENTTYPE_HOME", home.path, 1)
        defer { unsetenv("SILENTTYPE_HOME"); try? FileManager.default.removeItem(at: home) }
        let mouth = [UInt8](repeating: 1, count: 12 * 96 * 96), face = [UInt8](repeating: 2, count: mouth.count)
        let both = try XCTUnwrap(ClipStore.save(frames: mouth, frameCount: 12, label: "send it", silent: true, face: face))
        XCTAssertEqual(ClipStore.face(both), face)
        XCTAssertNil(ClipStore.face(try XCTUnwrap(ClipStore.save(frames: mouth, frameCount: 12, label: "send it", silent: true))))
        ClipStore.delete(both.id)
        XCTAssertNil(ClipStore.face(both))
    }
}

final class VoiceScoreTests: XCTestCase {
    func testCountsWrongMissingAndAddedWords() {
        let m = VoiceScore.Model(id: "a", readings: [
            ("Send me the deck.", "send me the deck"),
            ("Send me the deck.", "Send me a deck"),
            ("Send me the deck.", "Send the deck now"),
        ])
        XCTAssertEqual(m.words, 12)
        XCTAssertEqual(m.wrong, 3)
        XCTAssertEqual(m.misses.map(\.heard), ["Send me a deck", "Send the deck now"])
        XCTAssertEqual(m.percent, "75%")
    }

    func testNeverRoundsUpToPerfect() {
        let sentence = Array(repeating: "word", count: 400).joined(separator: " ")
        XCTAssertEqual(VoiceScore.Model(id: "a", readings: [(sentence, sentence + " extra")]).percent, "99%")
        XCTAssertEqual(VoiceScore.Model(id: "a", readings: [(sentence, sentence)]).percent, "100%")
    }

    func testHearingNothingIsZero() {
        XCTAssertEqual(VoiceScore.Model(id: "a", readings: [("Send me the deck.", "")]).percent, "0%")
        XCTAssertEqual(VoiceScore.Model(id: "a", readings: [("Hi.", "far too many words here")]).accuracy, 0)
    }

    func testBestModelComesFirst() {
        let worse = VoiceScore.Model(id: "worse", readings: [("Send me the deck.", "Send me a neck")])
        let better = VoiceScore.Model(id: "better", readings: [("Send me the deck.", "Send me the deck")])
        XCTAssertEqual(VoiceScore(date: Date(), sentences: 1, models: [worse, better]).models.map(\.id), ["better", "worse"])
    }

    func testSentencesHaveNothingSpelledTwoWays() {
        XCTAssertEqual(Set(VoiceScore.testSentences).count, 20)
        for s in VoiceScore.testSentences { XCTAssertNil(s.rangeOfCharacter(from: .decimalDigits), s) }
    }

    func testSavesAndLoads() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        setenv("SILENTTYPE_HOME", home.path, 1)
        defer { unsetenv("SILENTTYPE_HOME"); try? FileManager.default.removeItem(at: home) }
        XCTAssertNil(VoiceScore.load())
        let score = VoiceScore(date: Date(timeIntervalSince1970: 1_000_000), sentences: 1,
                               models: [.init(id: "a", readings: [("Send me the deck.", "Send me a deck")])])
        try score.save()
        XCTAssertEqual(VoiceScore.load(), score)
    }
}

final class ModelCacheTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try add("26C62/old")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func add(_ copy: String) throws {
        let bundle = folder.appendingPathComponent(copy).appendingPathComponent("a.bundle")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data(count: 1_000).write(to: bundle.appendingPathComponent("weights"))
    }

    func testClearsOnlyWhenLarge() throws {
        try add("26C62/new")
        XCTAssertFalse(ModelCache.clearIfLarge(folder, limit: 2_000))
        XCTAssertEqual(ModelCache.copies(folder), ["26C62/old", "26C62/new"])
        XCTAssertTrue(ModelCache.clearIfLarge(folder, limit: 1_999))
        XCTAssertEqual(ModelCache.copies(folder), [])
        XCTAssertFalse(ModelCache.clearIfLarge(folder, limit: 0))
    }

    func testRemovesOnlyTheExtraCopies() throws {
        let before = ModelCache.copies(folder)
        try add("26C62/tuned")
        ModelCache.remove(ModelCache.copies(folder).subtracting(before), from: folder)
        XCTAssertEqual(ModelCache.copies(folder), before)
    }
}
