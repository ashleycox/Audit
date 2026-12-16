import AVFAudio
import XCTest

@MainActor
final class SoundWindowTests: EditorTestCase {
    func testDeletingAndRestoringTheWholeSoundUpdatesTheEditor() throws {
        let app = try openTestSound()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        let empty = app.buttons["emptyEditor.record"].ready()
        app.typeKey("z", modifierFlags: .command)
        empty.waitUntilGone()
        app.buttons["selectionReadout"].ready()
        app.typeKey("z", modifierFlags: [.command, .shift])
        empty.ready()
    }

    func testCancelEffectRestoresKeyboardEditing() throws {
        let app = try openTestSound()
        app.typeKey("a", modifierFlags: .command)
        choose(app, "Effects", "Change Volume…")
        let preview = app.buttons["effect.preview"].ready()
        XCTAssertTrue(preview.isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        preview.waitUntilGone()
        app.typeKey(.delete, modifierFlags: [])
        app.buttons["emptyEditor.record"].ready()
    }

    /// Use a known mono tone. Checking decoded samples after reopening catches
    /// a save that merely clears the edited flag or writes to another URL.
    func testApplySaveCloseAndReopen() throws {
        let source = try makeSound()
        let app = try launch(opening: source)
        app.buttons["selectionReadout"].ready()
        XCTAssertFalse(app.buttons["newDocument.sound"].exists)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("g", modifierFlags: [.command, .option])
        let apply = app.buttons["Apply"].ready()
        apply.click()
        apply.waitUntilGone()
        XCTAssertTrue(item(app, "Edit", "Undo").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("s", modifierFlags: .command)
        try checkAudio(at: source, peak: 0.5 * pow(10, -3.0 / 20))
        app.typeKey("w", modifierFlags: .command)
        app.buttons["selectionReadout"].waitUntilGone()
        reopen(source, in: app)
        app.buttons["selectionReadout"].ready()
        XCTAssertEqual(app.windows.count, 1)
    }

    func testExportWritesASecondPlayableFileAndLeavesTheSourceAlone() throws {
        let source = try makeSound()
        let bytes = try Data(contentsOf: source)
        let app = try launch(opening: source)
        app.buttons["selectionReadout"].ready()
        app.typeKey("e", modifierFlags: [.command, .shift])
        let sheet = app.windows.firstMatch.sheets.firstMatch
        let name = sheet.textFields["export.fileName"].ready()
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeAndCheck("Delivery")
        let start = sheet.buttons["export.start"].ready()
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        start.click()
        let output = source.deletingLastPathComponent().appending(path: "Delivery.wav")
        try checkAudio(at: output, peak: 0.5)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        app.typeKey(.escape, modifierFlags: [])
        start.waitUntilGone()
        app.typeKey("w", modifierFlags: .command)
        app.buttons["selectionReadout"].waitUntilGone()
        reopen(output, in: app)
        app.buttons["selectionReadout"].ready()
    }

    private func checkAudio(at url: URL, peak: Double) throws {
        // The file already exists during Save, so wait for the expected
        // signal, not just for a path or modification time to appear.
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            // During Export the destination does not exist yet. Avoid
            // reporting a decoding error before the file has been published.
            guard FileManager.default.fileExists(atPath: url.path),
                  let file = try? AVAudioFile(forReading: url), file.length == 48_000,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48),
                  (try? file.read(into: buffer)) != nil, buffer.frameLength == 48,
                  let samples = buffer.floatChannelData?[0] else { return false }
            return abs(Double(samples[12]) - peak) < 0.0001 && abs(Double(samples[36]) + peak) < 0.0001
        }, object: nil)
        wait(for: [written], timeout: 15)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
        XCTAssertEqual(file.processingFormat.sampleRate, 48_000)
    }
}
