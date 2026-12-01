import AppKit
import Testing
@testable import AUdit

@MainActor struct SpeechPreviewLengthSettingsTests {
    @Test func previewLengthAcceptsWholeCountsAndLocalNumberGrouping() {
        let english = Locale(identifier: "en_GB")
        let arabic = Locale(identifier: "ar_EG")
        #expect(SpeechPreviewLength.parse("1", locale: english) == 1)
        #expect(SpeechPreviewLength.parse("12,000", locale: english) == 12_000)
        #expect(SpeechPreviewLength.parse("٢٤٠", locale: arabic) == 240)
        #expect(SpeechPreviewLength.parse(String(Int.max), locale: english) == Int.max)
        // Cover malformed grouping, fractions, scientific notation, and values beyond Int.max. A count field
        // must parse the entire localized input and reject an unrepresentable count.
        for input in ["", "0", "-1", "2.5", "1,2", "1e3", "24 characters", String(UInt64.max)] {
            #expect(SpeechPreviewLength.parse(input, locale: english) == nil)
        }
    }

    @Test func malformedSavedValuesUseTheFactoryLength() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(SpeechPreviewLength.value(in: defaults) == 240)
        for invalid: Any in [0, -5, false, true, 3.5, "120", Data()] as [Any] {
            defaults.set(invalid, forKey: SpeechPreviewLength.key)
            #expect(SpeechPreviewLength.value(in: defaults) == 240)
        }
        defaults.set(Int.max, forKey: SpeechPreviewLength.key)
        #expect(SpeechPreviewLength.value(in: defaults) == Int.max)
    }

    @Test func searchFocusesThePreviewLengthAndValidEditsSurviveClosingSettings() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.matches("preview length characters") })
        #expect(entry.key == SpeechPreviewLength.key)
        let first = SettingsWindowController(defaults: defaults)
        let window = try #require(first.window)
        defer { window.close() }
        let field = try await reveal(entry, in: first)
        #expect(field.string == "240")
        field.selectAll(nil)
        field.insertText("905", replacementRange: field.selectedRange())
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(SpeechPreviewLength.value(in: defaults) == 905)
        field.selectAll(nil)
        field.insertText("3.7", replacementRange: field.selectedRange())
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(SpeechPreviewLength.value(in: defaults) == 905)
        #expect(entry.changed(in: defaults, shortcuts: first.navigation.shortcuts))
        #expect(entry.summary(in: defaults, shortcuts: first.navigation.shortcuts)?.contains("905") == true)
        window.close()

        let reopened = SettingsWindowController(defaults: defaults)
        defer { reopened.window?.close() }
        #expect(try await reveal(entry, in: reopened).string == "905")
        reopened.navigation.reset([entry])
        #expect(SpeechPreviewLength.value(in: defaults) == 240)
        #expect(try await reveal(entry, in: reopened).string == "240")
        #expect(!entry.changed(in: defaults, shortcuts: reopened.navigation.shortcuts))
    }

    private func reveal(_ entry: SettingEntry, in controller: SettingsWindowController) async throws -> NSTextView {
        let window = try #require(controller.window)
        controller.navigation.show(entry.pane, setting: entry)
        await controller.navigation.revealTask?.value
        window.contentView?.layoutSubtreeIfNeeded()
        return try #require(window.firstResponder as? NSTextView)
    }
}
