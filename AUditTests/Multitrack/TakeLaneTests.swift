import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TakeLaneTests {
    private let domain = UUID().uuidString

    @Test func repeatedPassesStayAlignedAndCompIsNonDestructive() async throws {
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let track = TimelineTrack(name: "Narration", format: .mono)
        let audio = try AudioClip(samples: [[Float](repeating: 0.125, count: 4800)], sampleRate: 48000)
        let capture = CaptureResult(takes: [.init(track: track.id, audio: audio, inserts: [])], warning: nil,
                                    recoveryFolder: .temporaryDirectory, origin: 10, masterInserts: [])
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, finishCapture: { _ in capture })
        session.load(.init(tracks: [track]))
        defer { session.close() }
        #expect(!session.canPerform(.manageTakes))
        for _ in 1...2 {
            session.anchor = 18
            session.recording = true
            session.recordingToLanes = true
            session.finishRecording()
            let task = try #require(session.captureTransition)
            #expect(await task.value)
            #expect(session.position == 18)
        }
        let recorded = session.project.takes(for: track.id)
        #expect(recorded.count == 2 && recorded.allSatisfy(\.muted))
        #expect(session.project.audibleTracks.count == 1)
        #expect(session.canPerform(.manageTakes))
        let range = 1200..<3500
        let plan = try session.project.comping(recorded[1].id, within: range, fade: 240, linked: false)
        #expect(plan.joins == [240, 240])
        #expect(plan.project.duration == 4810)
        #expect(plan.project.tracks[0].regions.count == 3)
        #expect(plan.project.takes(for: track.id).map(\.regions) == recorded.map(\.regions))
        let package = URL.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
        defer { try? FileManager.default.removeItem(at: package) }
        try TimelineArchive.write(plan.project, to: package)
        let reopened = try TimelineArchive.read(from: package)
        #expect(reopened.takes(for: track.id).count == 2)
        #expect(reopened.tracks[0].regions == plan.project.tracks[0].regions)
        #expect(reopened.assets.count == 2)
    }

    @Test func microphoneGroupChangesTogetherOrRejectsThePass() throws {
        let tracks = [TimelineTrack(name: "Left"), TimelineTrack(name: "Right")]
        var project = TimelineProject(tracks: tracks)
        for value in [Float(0.125), Float(-0.25)] {
            let pass = UUID()
            for track in tracks {
                let id = UUID()
                project.assets[id] = try AudioClip(samples: [[Float](repeating: value, count: 240)], sampleRate: project.sampleRate)
                try project.addTake(.init(asset: id, name: track.name, start: 0, source: 0..<240),
                                    on: track.id, pass: pass, originalPass: UUID())
            }
        }
        let lane = try #require(project.takes(for: tracks[0].id).last)
        let chosen = try project.comping(lane.id, within: 80..<160, fade: 10, linked: true)
        #expect(chosen.targets == Set(tracks.map(\.id)))
        for track in tracks {
            let comp = try #require(chosen.project.tracks.first { $0.id == track.id })
            let region = try #require(comp.regions.first { $0.start <= 120 && $0.end > 120 })
            #expect(chosen.project.assets[region.asset]?.interleaved(120..<121) == [-0.25])
        }
        let right = try #require(project.tracks.firstIndex { $0.id == tracks[1].id })
        project.tracks[right].locked = true
        #expect(throws: TimelineFailure.self) { try project.comping(lane.id, within: 80..<160, fade: 10, linked: true) }
        #expect(try project.comping(lane.id, within: 80..<160, fade: 10, linked: false).targets == [tracks[0].id])
    }

    @Test func laneBrowserUsesTheVisiblePassageAndRestoresItOnUndo() async throws {
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let track = TimelineTrack(name: "Piano", format: .mono)
        var project = TimelineProject(tracks: [track])
        for number in 1...4 {
            let id = UUID()
            let tone = (0..<48000).map { i in Float(0.2 * sin(Double(i) * 0.04 + sin(Double(i) * 0.1) * Double(number))) }
            project.assets[id] = try AudioClip(samples: [tone], sampleRate: project.sampleRate)
            try project.addTake(.init(asset: id, name: "Piano", start: number * 800, source: 0..<48000),
                                on: track.id, pass: UUID(), originalPass: UUID())
        }
        let player = SilentTimelinePlayback()
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: player)
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        session.load(project)
        session.selection = 12000..<34000
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(TakeLaneView(session: session, destination: track.id) {}
            .shortcutScope(EditingSheetShortcuts.takes)
            .defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))))
        panel.isReleasedWhenClosed = false
        defer { panel.close(); session.close() }
        for (width, height, appearance) in [(720, 535, NSAppearance.Name.aqua), (850, 560, .darkAqua)] {
            panel.setContentSize(NSSize(width: width, height: height))
            try captureQualityWindow(panel, name: "takes-\(width)", appearance: appearance)
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        let catalogue = EditingSheetShortcuts.targets.filter { $0.applies(toScope: EditingSheetShortcuts.takes) }
        let discovered = Set(InterfaceShortcuts().controls(in: panel).map(\.target))
        #expect(catalogue.isSubset(of: discovered), "Missing \(catalogue.subtracting(discovered).map(\.title))")
        let keys = EditingSheetKeys(panel, defaults)
        let anchor = session.position
        let original = project.tracks[0].regions
        for (letter, code) in [("b", UInt16(11)), ("n", 45), ("h", 4), ("h", 4)] {
            try keys.press(letter, code)
            await session.playbackRequest?.value
            #expect(player.isRunning && player.bounds.lowerBound == 0)
            #expect(session.project.tracks[0].regions == original && session.selection == 12000..<34000)
        }
        try keys.press("s", 1)
        try keys.press("p", 35)
        await session.playbackRequest?.value
        #expect(player.isRunning && player.bounds.lowerBound == 12000)
        try keys.press("s", 1)
        #expect(!player.isRunning && session.position == anchor)
        try keys.press("c", 8)
        await session.playbackRequest?.value
        #expect(player.isRunning && player.bounds.lowerBound == 0)
        undo.beginUndoGrouping()
        defer { if undo.groupingLevel > 0 { undo.endUndoGrouping() } }
        try keys.press("u", 32)
        #expect(!player.isRunning)
        undo.endUndoGrouping()
        #expect(session.project.tracks[0].regions.count == 3)
        let decisions = TakeDecisions(comp: session.project.tracks[0], lanes: session.project.takes(for: track.id))
        #expect(decisions.passages.count == 3)
        #expect(decisions.passages[1].lane == session.project.takes(for: track.id).last?.id)
        #expect(decisions.passages[1].fade?.count == 480)
        try captureQualityWindow(panel, name: "take-lanes", appearance: .aqua)
        await Task.yield()
        try keys.press("z", 6)
        #expect(session.project.tracks[0].regions == project.tracks[0].regions)
    }
}
