import AVFAudio
import XCTest

/// Foreground checks run one at a time. The separate bundle identifier is
/// important even for read-only tests, as launch() terminates a running copy
/// of its target. Never let a Debug run target the editor somebody is using.
@MainActor
class EditorTestCase: XCTestCase {
    enum Startup: String { case sound, project, open, noDocument = "none" }

    func launch(_ startup: Startup? = nil, opening url: URL? = nil) throws -> XCUIApplication {
        #if AUDIT_INTERACTIVE_TESTS
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-NSQuitAlwaysKeepsWindows", "NO",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        if let startup { app.launchArguments += ["-launchAction", startup.rawValue] }
        if let url { app.open(url) } else { app.launch() }
        addTeardownBlock { @MainActor in app.terminate() }
        return app
        #else
        // This guard also protects an accidental manual choice of test host.
        throw NSError(domain: "Use the AUdit Interactive Tests scheme", code: 1)
        #endif
    }

    /// Opening another URL can launch a second process while XCTest still
    /// queries the first. Close the document in the test, then make sure
    /// the original process is gone so the new window comes from disk.
    func reopen(_ url: URL, in app: XCUIApplication) {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.open(url)
    }

    /// Menu contents can change on validation. Resolve the item after the
    /// menu opens, even if its command has a default key.
    func item(_ app: XCUIApplication, _ menu: String, _ title: String) -> XCUIElement {
        app.menuBars.menuBarItems[menu].ready().click()
        return app.menuItems[title].ready()
    }

    func choose(_ app: XCUIApplication, _ menu: String, _ title: String) {
        let command = item(app, menu, title)
        XCTAssertTrue(command.isEnabled)
        command.click()
    }

    func temporaryFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func makeSound() throws -> URL {
        let url = try temporaryFolder().appending(path: "audit-demo.wav")
        try writeTone(to: url)
        return url
    }

    func writeTone(to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<48_000 { samples[index] = 0.5 * sin(Float(index) * .pi / 24) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        file.close()
    }

    /// Start each editing test with its own WAV and wait until the
    /// waveform has replaced the empty editor before sending shortcuts.
    func openTestSound() throws -> XCUIApplication {
        let app = try launch(opening: makeSound())
        app.buttons["selectionReadout"].ready()
        return app
    }
}

extension XCUIElement {
    /// Send one key at a time through the field editor. Bulk text events
    /// can lose characters when a live search or export preview refreshes
    /// between events. Check the value before committing the edit.
    @MainActor func typeAndCheck(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        for character in text {
            typeKey(character.lowercased(), modifierFlags: character.isUppercase ? .shift : [])
        }
        XCTAssertEqual(value as? String, text, file: file, line: line)
    }

    /// Wait on UI state instead of assuming a particular animation duration.
    @MainActor @discardableResult
    func ready(file: StaticString = #filePath, line: UInt = #line) -> Self {
        XCTAssertTrue(exists || waitForExistence(timeout: 10), "Missing \(self)", file: file, line: line)
        return self
    }

    @MainActor func waitUntilGone(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(!exists || waitForNonExistence(timeout: 10), "Still present \(self)", file: file, line: line)
    }
}
