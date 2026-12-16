import XCTest

@MainActor
final class PreferencesWindowTests: EditorTestCase {
    func testSettingsSearchDoesNotSendEditingKeysToTheSound() throws {
        let app = try openTestSound()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.firstMatch
        let search = settings.searchFields.matching(identifier: "settings.search").firstMatch.ready()
        search.click()
        search.typeAndCheck("rewind")
        search.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(search.value as? String, "rewin")
        search.typeKey(.return, modifierFlags: [])
        settings.buttons["settingReview.back"].ready().click()
        // Back to Results selects the query. One delete should clear it,
        // even when all samples in the document are selected as well.
        search.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(search.value as? String, "")
        search.typeKey("w", modifierFlags: .command)
        search.waitUntilGone()
        XCTAssertTrue(item(app, "Effects", "Change Volume…").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testProjectSettingsCloseWithoutClosingTheDocument() throws {
        let app = try launch(.project)
        let empty = app.buttons["emptyEditor.addStereoTrack"].ready()
        choose(app, "File", "Project Settings…")
        let settings = app.windows.firstMatch
        let search = settings.searchFields.matching(identifier: "settings.search").firstMatch.ready()
        app.typeKey("w", modifierFlags: .command)
        search.waitUntilGone()
        empty.ready().click()
        empty.waitUntilGone()
    }

    func testCustomShortcutPresetCanBeCreatedWithoutChangingDefault() throws {
        let app = try launch(.noDocument)
        choose(app, "AUdit", "Keyboard Shortcuts…")
        let presets = app.popUpButtons["shortcuts.preset"].ready()
        app.descendants(matching: .any)["MenuButton"].firstMatch.ready().click()
        app.menuItems["Duplicate Preset…"].ready().click()
        let name = app.textFields["shortcuts.copyName"].ready()
        name.typeAndCheck("Studio")
        app.buttons["shortcuts.copy"].ready().click()
        name.waitUntilGone()
        presets.click()
        XCTAssertTrue(app.menuItems["Default"].ready().isEnabled)
        XCTAssertTrue(app.menuItems["Studio"].ready().isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }
}
