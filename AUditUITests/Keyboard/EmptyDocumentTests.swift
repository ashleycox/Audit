import XCTest

@MainActor
final class EmptyDocumentTests: EditorTestCase {
    func testCancellingTrackEffectsRestoresTheEmptySound() throws {
        let app = try launch(.sound)
        let record = app.buttons["emptyEditor.record"].ready()
        choose(app, "Effects", "Track Effects…")
        let save = app.buttons["Save Inserts"].ready()
        app.typeKey(.escape, modifierFlags: [])
        save.waitUntilGone()
        record.ready()
        XCTAssertFalse(item(app, "View", "Mixer").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testFirstLaunchOpensExactlyOneSoundFromTheChooser() throws {
        // Omit launchAction to exercise the actual factory default.
        let app = try launch()
        let sound = app.buttons["newDocument.sound"].ready()
        app.buttons["newDocument.project"].ready()
        sound.click()
        app.buttons["emptyEditor.openDocument"].ready()
        sound.waitUntilGone()
        XCTAssertEqual(app.windows.count, 1)
    }

    func testKeyboardCanChooseAProjectWithoutAlsoOpeningASound() throws {
        let app = try launch()
        app.buttons["newDocument.project"].ready()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        app.buttons["emptyEditor.addMonoTrack"].ready()
        XCTAssertFalse(app.buttons["emptyEditor.openDocument"].exists)
        XCTAssertEqual(app.windows.count, 1)
    }

    func testChangeVolumeIsDimmedInANewDocument() throws {
        let app = try launch(.sound)
        app.buttons["emptyEditor.record"].ready()
        app.staticTexts["editor.emptyFormat"].ready()
        XCTAssertFalse(app.buttons["selectionReadout"].exists)
        XCTAssertFalse(item(app, "Effects", "Change Volume…").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCancellingTheStartupOpenPanelDoesNotMakeAnUntitledDocument() throws {
        let app = try launch(.open)
        let cancel = app.buttons["Cancel"].firstMatch.ready()
        cancel.click()
        cancel.waitUntilGone()
        XCTAssertFalse(app.buttons["newDocument.sound"].exists)
        XCTAssertFalse(app.buttons["emptyEditor.record"].exists)
        app.typeKey("n", modifierFlags: .command)
        app.buttons["emptyEditor.openDocument"].ready()
        XCTAssertEqual(app.windows.count, 1)
    }

    func testNoDocumentLeavesTheMenuAvailable() throws {
        let app = try launch(.noDocument)
        app.menuBars.menuBarItems["File"].ready()
        XCTAssertEqual(app.windows.count, 0)
        app.typeKey("n", modifierFlags: [.command, .shift])
        app.buttons["emptyEditor.addStereoTrack"].ready()
    }

    func testClosingTheFrontWindowReturnsCommandsToTheSound() throws {
        let app = try launch(.sound)
        app.buttons["emptyEditor.openDocument"].ready()
        app.typeKey("n", modifierFlags: [.command, .shift])
        let project = app.buttons["emptyEditor.addMonoTrack"].ready()
        XCTAssertTrue(item(app, "File", "Project Settings…").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("w", modifierFlags: .command)
        project.waitUntilGone()
        app.buttons["emptyEditor.openDocument"].ready()
        XCTAssertFalse(item(app, "File", "Project Settings…").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }
}
