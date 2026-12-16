import Foundation
import Testing
@testable import AUdit

@MainActor struct EditorNavigationTests {
    private func makeSession(defaults: UserDefaults = .standard) throws -> EditorSession {
        EditorSession(clip: try AudioClip.silence(frames: 10_000, sampleRate: 1000, channels: 2), displayName: "Navigation", defaults: defaults)
    }

    @Test func nudgesFollowVisibleDurationAndDoNotChangePlayhead() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(NavigationUnit.percent.rawValue, forKey: NavigationDistance.fineEdge.unitKey)
        let session = try makeSession(defaults: defaults)
        defer { session.close() }
        session.setVisibleRange(0..<1000)
        session.seek(to: 500)
        session.select(200..<600)
        session.perform(.nudgeStartLater)
        // One percent of the visible thousand frames is ten. The nudge should affect only the relevant
        // bracket, leaving the playhead free to move independently.
        #expect(session.selection == 210..<600)
        session.perform(.nudgeFinishEarlier)
        #expect(session.selection == 210..<590)
        #expect(session.position == 500)
        session.perform(.pageForward)
        #expect(session.position == 1500)
    }

    @Test func selectionMemoryAndCueOperations() throws {
        let session = try makeSession()
        defer { session.close() }
        session.select(50..<250)
        session.perform(.storeSelection)
        session.perform(.cueAtStart)
        session.perform(.cueAtFinish)
        #expect(session.cues == [50, 250])
        session.select(10..<40)
        session.perform(.startToNextCue)
        #expect(session.selection == 50..<10_000)
        session.perform(.recallSelection)
        #expect(session.selection == 50..<250)
    }

    @Test func scrollingPreservesPlayhead() throws {
        let session = try makeSession()
        defer { session.close() }
        session.setVisibleRange(0..<100)
        session.perform(.scrollForward)
        #expect(session.visibleRange == 50..<150)
        #expect(session.position == 0)
        session.perform(.scrollBackward)
        #expect(session.visibleRange == 0..<100)
    }
}
