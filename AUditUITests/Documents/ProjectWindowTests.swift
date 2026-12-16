import XCTest

@MainActor
final class ProjectWindowTests: EditorTestCase {
    func testCancelFirstRecordingReturnsToTheEmptyTimeline() throws {
        let app = try launch(.project)
        let add = app.buttons["emptyEditor.addMonoTrack"].ready()
        choose(app, "Transport", "Set Up Recording…")
        // Inspect the setup sheet without starting the microphone or a level check.
        let start = app.buttons["recordSetup.start"].ready()
        XCTAssertFalse(app.buttons["recordSetup.done"].exists)
        app.typeKey(.escape, modifierFlags: [])
        start.waitUntilGone()
        add.ready().click()
        add.waitUntilGone()
        XCTAssertTrue(item(app, "View", "Mixer").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testMixerFollowsTracksAndReturnsKeyboardControlToTheEditor() throws {
        let app = try launch(.project)
        app.buttons["emptyEditor.addMonoTrack"].ready().click()
        choose(app, "Tracks", "Stereo Track")
        choose(app, "View", "Mixer")
        let previous = app.buttons["mixer.previous"].ready()
        let next = app.buttons["mixer.next"].ready()
        // Either end is possible depending on which lane last had focus.
        // Browsing to the other end must reverse the enabled buttons.
        XCTAssertNotEqual(previous.isEnabled, next.isEnabled)
        let step = previous.isEnabled ? previous : next
        let back = previous.isEnabled ? next : previous
        step.click()
        XCTAssertTrue(back.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(step.isEnabled)
        app.buttons["mixer.return"].ready().click()
        app.typeKey("z", modifierFlags: .command)
        XCTAssertFalse(previous.ready().isEnabled)
        XCTAssertFalse(next.ready().isEnabled)
    }

    func testLeavingTheTrackListAndReturningPreservesTheEditTarget() throws {
        let app = try practiceSound()
        choose(app, "Tracks", "Mono Track")
        let selectors = app.checkBoxes.matching(NSPredicate(format: "identifier BEGINSWITH %@", "track.select."))
        selectors.element(boundBy: 1).ready()
        XCTAssertEqual(selectors.count, 2)
        // Moving between areas must leave the checkboxes alone. A right
        // arrow after returning must move the playhead in the timeline.
        func editTarget() throws -> [Bool] {
            try selectors.allElementsBoundByIndex.map { try XCTUnwrap($0.value as? NSNumber).boolValue }
        }
        let selection = try editTarget()
        XCTAssertEqual(selection, [false, true])
        let clock = app.staticTexts["playheadPosition"].ready()
        let position = try XCTUnwrap(clock.value as? String)
        choose(app, "Window", "Focus Next Editor Area")
        choose(app, "Window", "Return to Starting Control")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertNotEqual(try XCTUnwrap(clock.value as? String), position)
        XCTAssertEqual(try editTarget(), selection)
    }

    func testUndoAddingATrackRestoresTheOriginalSound() throws {
        let app = try practiceSound()
        let waveform = app.buttons["selectionReadout"]
        choose(app, "Tracks", "Mono Track")
        waveform.waitUntilGone()
        XCTAssertTrue(item(app, "File", "Save Mix or Project As…").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("z", modifierFlags: .command)
        waveform.ready()
        XCTAssertFalse(item(app, "View", "Mixer").isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }
}

extension ProjectWindowTests {
    /// Start with a version-one document to exercise opening a project that
    /// predates optional clip properties. Using the current writer here
    /// would silently modernise the input whenever the format changes.
    func testMoveAClipInAnOlderProjectSaveAndReopen() throws {
        let package = try temporaryFolder().appending(path: "Interview.auditproject", directoryHint: .isDirectory)
        let media = package.appending(path: "Media", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let asset = UUID(), track = UUID()
        try writeTone(to: media.appending(path: asset.uuidString + ".caf"))
        let url = package.appending(path: "Project.json")
        let original = """
            {"version":1, "sampleRate":48000, "masterGainDB":0, "masterInserts":[],
             "tracks":[{"id":"\(track)", "name":"Interview", "retainedEnd":0,
                        "gainDB":0, "pan":0, "muted":false, "solo":false, "locked":false,
                        "armed":false, "monitorsInput":false, "inserts":[],
                        "regions":[{"id":"\(UUID())", "name":"Intro", "asset":"\(asset)",
                                    "source":[0,48000], "start":0, "fadeIn":0, "fadeOut":0}]}]}
            """
        try Data(original.utf8).write(to: url, options: .withoutOverwriting)
        let app = try launch(opening: package)
        // A one-track project has a single timeline and no track list.
        // Its accessible name comes from the saved track, not the filename.
        let lane = app.buttons["Interview timeline"].ready()
        app.menuBars.menuBarItems["Tracks"].ready().click()
        app.menuItems["Clips"].ready().hover()
        let settings = app.menuItems["Clip Settings…"].ready()
        XCTAssertTrue(settings.isEnabled)
        // Open the submenu with the pointer, then press Return. This
        // exercises keyboard activation without asking accessibility to
        // find the menu item again after the sheet has replaced the menu.
        settings.hover()
        app.typeKey(.return, modifierFlags: [])
        let sheet = app.windows.firstMatch.sheets.firstMatch
        // The gain field should already have focus. Send keys to the sheet
        // so the test cannot give the field focus on the editor's behalf.
        let gain = sheet.textFields["clip.gain"].ready()
        XCTAssertEqual(gain.label, "Gain (dB)")
        sheet.typeKey("a", modifierFlags: .command)
        sheet.typeKey("3", modifierFlags: [])
        XCTAssertEqual(gain.value as? String, "3")
        let start = sheet.textFields["Timeline start (frames)"].ready()
        sheet.typeKey(.tab, modifierFlags: [])
        sheet.typeKey("a", modifierFlags: .command)
        // Exercise the editor's numeric shortcuts with a field in focus.
        // Send each key through the responder chain and confirm what Apply
        // will receive before checking the saved manifest.
        for digit in "24000" { sheet.typeKey(String(digit), modifierFlags: []) }
        XCTAssertEqual(start.value as? String, "24000")
        sheet.buttons["Apply"].ready().click()
        start.waitUntilGone()
        app.typeKey("s", modifierFlags: .command)
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let data = try? Data(contentsOf: url),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tracks = manifest["tracks"] as? [[String: Any]],
                  let clips = tracks.first?["regions"] as? [[String: Any]] else { return false }
            return clips.first?["start"] as? Int == 24_000
                && clips.first?["source"] as? [Int] == [0, 48_000]
                && clips.first?["storedGainDB"] as? Double == 3
        }, object: nil)
        wait(for: [saved], timeout: 15)
        app.typeKey("w", modifierFlags: .command)
        lane.waitUntilGone()
        reopen(package, in: app)
        lane.ready()
        let duration = app.staticTexts["editor.duration"].ready()
        XCTAssertTrue((duration.value as? String ?? duration.label).contains("0:01.500"))
    }
}
