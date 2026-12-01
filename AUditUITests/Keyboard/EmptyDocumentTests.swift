import XCTest

@MainActor
final class EmptyDocumentTests: XCTestCase {
    func testChangeVolumeIsDimmedInANewDocument() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Ignore restored windows so the Effects menu is evaluated against the new empty document.
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-NSQuitAlwaysKeepsWindows", "NO"]
        app.launch()
        defer { app.terminate() }

        let selection = app.buttons["selectionReadout"]
        XCTAssertTrue(selection.waitForExistence(timeout: 3))
        let effects = app.menuBars.menuBarItems["Effects"]
        effects.click()
        let changeVolume = effects.menuItems["Change Volume…"]
        XCTAssertTrue(changeVolume.exists)
        XCTAssertFalse(changeVolume.isEnabled)
    }
}
