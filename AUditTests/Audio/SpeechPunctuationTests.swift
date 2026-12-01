import Foundation
import Testing
@testable import AUdit

struct SpeechPunctuationTests {
    @Test func speakNoneLeavesPhrasingAndFormattingToTheVoice() throws {
        let input = "Isn't it here…?\n\n“Take two,” she said."
        #expect(try SpeechGeneratorOptions().preparingSpokenText(input) == input)
    }

    @Test func thePreviewCountsWholeScriptCharactersBeforeExpandingPunctuation() throws {
        var options = SpeechGeneratorOptions()
        options.punctuation = .some
        options.rules = [.init(punctuation: "!", speakAs: "exclamation mark")]
        // Combining marks and the emoji sequence each count as one script character. Expanding the
        // punctuation name after limiting the excerpt avoids splitting either grapheme or truncating the
        // name.
        let text = "  \ne\u{301}🧑🏾‍💻! encore"
        #expect(try options.preparingSpokenText(text, previewLength: 3) == "e\u{301}🧑🏾‍💻 exclamation mark")
        #expect(try options.preparingSpokenText(text, previewLength: 1) == "e\u{301}")
        #expect(try options.preparingSpokenText(text, previewLength: .max).hasSuffix(" encore"))
        #expect(try options.preparingSpokenText(text).hasPrefix("  \n"))
        #expect(throws: AudioEditError.self) { try options.preparingSpokenText(text, previewLength: 0) }
    }

    @Test func speakAllNamesCommonAndInternationalPunctuation() throws {
        var options = SpeechGeneratorOptions()
        options.punctuation = .all
        #expect(try options.preparingSpokenText("[Wait…],why؟") == "left bracket Wait ellipsis right bracket comma why arabic question mark")
        #expect(try options.preparingSpokenText("Why⁉️") == "Why exclamation question mark")
        #expect(try options.preparingSpokenText("A—B\n= £5") == "A em dash B\nequals pound sign 5")
    }

    @Test func speakSomeUsesLongestMatchingEntryAndNeverRewritesSpokenNames() throws {
        var options = SpeechGeneratorOptions()
        options.punctuation = .some
        options.rules = [.init(punctuation: ".", speakAs: "dot"), .init(punctuation: "...", speakAs: "long.pause")]
        #expect(try options.preparingSpokenText("Wait...\nstop. [yes?]") == "Wait long.pause\nstop dot [yes?]")
        #expect(try options.preparingSpokenText("[yes?]") == "[yes?]")
    }

    @Test func namesAndPhrasingKeepSentenceEndingsOnTheirOriginalWords() throws {
        let input = "Wait, really?!\nNext."
        #expect(try SpeechPunctuation.apply(.all, rules: [], to: input) ==
                "Wait comma really question mark exclamation mark\nNext full stop")
        #expect(try SpeechPunctuation.apply(.all, rules: [], to: input, keepingPhrasing: true) ==
                "Wait, comma really?!\n\nquestion mark exclamation mark\nNext.\n\nfull stop")
        #expect(try SpeechPunctuation.apply(.none, rules: [], to: input, keepingPhrasing: true) == input)
    }

    @Test func aNamedMarkKeepsAnUnlistedSentenceEndingAndClosingQuoteTogether() throws {
        let rules = [SpeechPunctuationRule(punctuation: "?", speakAs: "question")]
        let input = "“Really?!” Next!"
        #expect(try SpeechPunctuation.apply(.some, rules: rules, to: input, keepingPhrasing: true) ==
                "“Really?!”\n\nquestion Next!")
    }

    @Test func aCustomSequenceContributesItsOriginalPhrasingAndOneUnexpandedName() throws {
        let rules = [SpeechPunctuationRule(punctuation: "...", speakAs: "long.pause"),
                     SpeechPunctuationRule(punctuation: ".", speakAs: "dot")]
        #expect(try SpeechPunctuation.apply(.some, rules: rules, to: "Wait... go.", keepingPhrasing: true) ==
                "Wait...\n\nlong.pause go.\n\ndot")
    }

    @Test func phrasingPreservesInternationalStopsAndAvoidsReadingCurrencyTwice() throws {
        #expect(try SpeechPunctuation.apply(.all, rules: [], to: "£5، حقًا؟", keepingPhrasing: true) ==
                "pound sign 5، arabic comma حقًا؟\n\narabic question mark")
    }

    @Test func namingNumericSeparatorsKeepsTheNumberInOnePhrase() throws {
        #expect(try SpeechPunctuation.apply(.all, rules: [], to: "1,250.75.", keepingPhrasing: true) ==
                "1 comma 250 full stop 75.\n\nfull stop")
    }

    @Test func closingBracketAndQuestionShareTheirOriginalPhraseEnding() throws {
        let rules = [SpeechPunctuationRule(punctuation: "]", speakAs: "right bracket")]
        #expect(try SpeechPunctuation.apply(.some, rules: rules, to: "[Really?]", keepingPhrasing: true) ==
                "[Really?]\n\nright bracket")
    }

    @Test func cancelledPreparationStopsBeforeExpandingInput() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SpeechPunctuation.apply(.all, rules: [], to: "Hello.")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func emptyAndInvalidRulesCannotConsumeInput() throws {
        let invalid = SpeechPunctuationRule(punctuation: "", speakAs: "empty")
        let word = SpeechPunctuationRule(punctuation: "A", speakAs: "letter")
        let emptyName = SpeechPunctuationRule(punctuation: ".", speakAs: "  ")
        #expect(try SpeechPunctuation.apply(.some, rules: [invalid, word, emptyName], to: "A.") == "A.")
    }

    @Test @MainActor func editingAndDeletingASavedDefaultKeepsTheLatestPronunciations() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let original = try SpeechPunctuationPreset.save(name: "  Dictation ", rules: SpeechPunctuationRule.startingList,
                                                        replacing: nil, defaults: defaults)
        var options = SpeechGeneratorOptions()
        options.punctuation = .some
        options.list = .init(rules: original.rules, presetID: original.id)
        options.save(defaults: defaults)
        #expect(SpeechGeneratorOptions.load(defaults: defaults) == options)
        let rules = [SpeechPunctuationRule(punctuation: ".", speakAs: "point")]
        let renamed = try SpeechPunctuationPreset.save(name: "Abbreviations", rules: rules, replacing: original, defaults: defaults)
        #expect(renamed.id == original.id)
        #expect(try SpeechGeneratorOptions.load(defaults: defaults).preparingSpokenText("a.b") == "a point b")

        try SpeechPunctuationPreset.delete(renamed, defaults: defaults)
        let custom = SpeechGeneratorOptions.load(defaults: defaults)
        #expect(custom.list.presetID == nil && custom.rules == rules)
        #expect(SpeechPunctuationPreset.load(defaults: defaults).isEmpty)
    }

    @Test @MainActor func staleEditsAndDuplicateNamesPreserveOtherWindowsPresets() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let one = try SpeechPunctuationPreset.save(name: "One", rules: [], replacing: nil, defaults: defaults)
        let two = try SpeechPunctuationPreset.save(name: "Two", rules: [], replacing: nil, defaults: defaults)
        let renamed = try SpeechPunctuationPreset.save(name: "First", rules: [], replacing: one, defaults: defaults)
        #expect(throws: (any Error).self) {
            try SpeechPunctuationPreset.save(name: "Unrelated", rules: [], replacing: one, defaults: defaults)
        }
        #expect(throws: (any Error).self) { try SpeechPunctuationPreset.delete(one, defaults: defaults) }
        #expect(throws: (any Error).self) {
            try SpeechPunctuationPreset.save(name: "  TWO", rules: [], replacing: nil, defaults: defaults)
        }
        #expect(SpeechPunctuationPreset.load(defaults: defaults) == [renamed, two])
    }
}
