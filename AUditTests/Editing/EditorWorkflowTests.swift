import AppKit
import XCTest
@testable import AUdit

@MainActor
final class EditorWorkflowTests: XCTestCase {
    private func sound() throws -> EditorSession {
        let frames = (0..<1000).map { Float($0) / 1000 }
        return EditorSession(clip: try AudioClip(samples: [frames, frames.map(-)], sampleRate: 48000), displayName: "Speech")
    }

    func testBracketsZoomCutAndUndo() throws {
        let session = try sound()
        let undo = UndoManager()
        session.undoManager = undo
        session.perform(.seekForward)
        XCTAssertEqual(session.position, 100)
        session.perform(.markStart)
        session.perform(.seekForward)
        session.perform(.markFinish)
        XCTAssertEqual(session.selection, 100..<200)
        // Capture the source after marking both brackets, then group the cut as a single user edit so its
        // undo can restore the original audio.
        let original = session.clip
        undo.beginUndoGrouping()
        session.perform(.cut)
        undo.endUndoGrouping()
        XCTAssertEqual(session.clip.frameCount, 900)
        XCTAssertEqual(session.selection, 100..<100)
        XCTAssertEqual(session.position, 100)
        XCTAssertEqual(session.transportLabel, "Stopped")
        XCTAssertEqual(session.clip.samples(channel: 0, in: 100..<110), original.samples(channel: 0, in: 200..<210))
        XCTAssertEqual(EditorSession.clipboard?.frameCount, 100)
        session.perform(.undo)
        XCTAssertEqual(session.clip.samples(channel: 1, in: 0..<1000), original.samples(channel: 1, in: 0..<1000))
        XCTAssertEqual(session.selection, 100..<200)
        session.perform(.zoomSelection)
        session.seek(to: 100)
        session.perform(.seekForward)
        XCTAssertEqual(session.position, 110)
    }

    func testGapOffAndCrossedMarkers() throws {
        let existing = UserDefaults.standard.object(forKey: "closeGapAfterDelete")
        defer { if let existing { UserDefaults.standard.set(existing, forKey: "closeGapAfterDelete") } else { UserDefaults.standard.removeObject(forKey: "closeGapAfterDelete") } }
        UserDefaults.standard.set(false, forKey: "closeGapAfterDelete")
        let session = try sound()
        session.select(100..<200)
        session.seek(to: 320)
        session.perform(.markStart)
        XCTAssertEqual(session.selection, 320..<1000)
        session.seek(to: 200)
        session.perform(.markFinish)
        XCTAssertEqual(session.selection, 0..<200)
        session.perform(.pause); session.perform(.deleteSelection)
        XCTAssertEqual(session.transportLabel, "Paused")
        XCTAssertEqual(session.clip.frameCount, 1000)
        XCTAssertEqual(session.clip.samples(channel: 0, in: 10..<20), [Float](repeating: 0, count: 10))
        XCTAssertEqual(session.clip.samples(channel: 0, in: 200..<201), [0.2])
    }

    func testCueEditsAreUndoableAndPersistedInSnapshot() throws {
        let session = try sound(), undo = UndoManager()
        session.undoManager = undo
        var saved: AudioClip?
        session.onChange = { saved = $0 }
        session.seek(to: 501)
        undo.beginUndoGrouping(); session.perform(.addCue); undo.endUndoGrouping()
        XCTAssertEqual(saved?.cueFrames, [501])
        session.perform(.undo)
        XCTAssertEqual(saved?.cueFrames, [])
    }

    func testNativeDocumentTypes() throws {
        XCTAssertTrue(NSDocumentController.shared.documentClass(forType: "com.microsoft.waveform-audio") == SoundDocument.self)
        XCTAssertTrue(NSDocumentController.shared.documentClass(forType: "com.tbmw.audit.project") == TimelineDocument.self)
    }
}
