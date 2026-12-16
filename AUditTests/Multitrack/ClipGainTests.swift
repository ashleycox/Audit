import AppKit
import SwiftUI
import Testing
@testable import AUdit

struct ClipGainTests {
    @Test func aClipGainEditSurvivesSaveAndChangesOnlyItsOccurrenceOfTheSource() async throws {
        let id = UUID()
        let audio = try AudioClip(samples: [[0.5, -0.5, 0.75], [-0.5, 0.5, -0.75]], sampleRate: 48_000)
        let first = TimelineRegion(asset: id, name: "First", start: 0, source: 0..<3, fadeIn: 2)
        // Reuse the source asset at a later position. Separate gain adjustments must apply to each occurrence
        // and invalidate the prepared playback without replacing shared source data.
        let second = TimelineRegion(asset: id, name: "Repeat", start: 3, source: 0..<3)
        var track = TimelineTrack(name: "Dialogue", regions: [first, second], format: .stereo)
        var project = TimelineProject(tracks: [track], assets: [id: audio])
        let before = try await TimelinePlaybackSource.prepare(project)
        let unadjusted = try await RegionDrawing.bins(for: second, track: track, project: project, visible: 3..<6, width: 3)
        track.regions[0].gainDB = 20 * log10(0.5)
        track.regions[1].gainDB = 20 * log10(2)
        project.tracks = [track]
        #expect(!before.matches(project))
        let adjusted = try await RegionDrawing.bins(for: track.regions[1], track: track, project: project, visible: 3..<6, width: 3)
        #expect(adjusted[0][0].high == 2 * unadjusted[0][0].high)

        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".audit")
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(project, to: url)
        let reopened = try TimelineArchive.read(from: url)
        #expect(reopened.tracks[0].regions.map(\.gainDB) == track.regions.map(\.gainDB))
        #expect(reopened.assets[id]?.interleaved(0..<3) == audio.interleaved(0..<3))
        let mix = try await TimelineMixer.render(reopened)
        #expect(mix.samples(channel: 0, in: 0..<6) == [0, -0.25, 0.375, 1, -1, 1.5])
        #expect(mix.samples(channel: 1, in: 0..<6) == [0, 0.25, -0.375, -1, 1, -1.5])
        let passage = TimelinePassage(project: reopened, trackIDs: [track.id], range: 3..<6, channel: .both)
        #expect(try await passage.dry(reopened.tracks[0], within: 3..<6).samples(channel: 0, in: 0..<3) == [1, -1, 1.5])
    }

    @Test @MainActor func clipSettingsShortcutAndAccessibilityOpenTheFocusedClipAndApplyOneUndoableGainEdit() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }), defaults: defaults)
        defer { session.close() }
        let id = UUID(), frames = 4_000
        let audio = try AudioClip(samples: [(0..<frames).map { Float(sin(Double($0) * 0.05)) * 0.6 }], sampleRate: 8_000)
        let first = TimelineRegion(asset: id, name: "Interview excerpt", start: 100, source: 0..<frames)
        let second = TimelineRegion(asset: id, name: "Another occurrence", start: frames + 1_000, source: 0..<frames)
        let track = TimelineTrack(name: "Dialogue", regions: [first, second], format: .mono)
        session.load(.init(sampleRate: audio.sampleRate, tracks: [track], assets: [id: audio]))
        session.position = 400
        session.selection = 150..<300
        let lane = LaneResponder(session: session, track: track)
        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcuts(for: .clipSettings).isEmpty)
        try store.assign(.init("g"), to: .clipSettings)
        lane.shortcuts = store
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "g", charactersIgnoringModifiers: "g", isARepeat: false, keyCode: 5))
        let action = try #require(lane.accessibilityCustomActions()?.first { $0.name == EditorCommand.clipSettings.title })
        try #require(action.handler?() == true)
        #expect(session.trackDialog == .clipSettings(track: track.id, region: first))
        session.trackDialog = nil
        lane.keyDown(with: key)
        let presentation = try #require(session.trackDialog)
        #expect(presentation == .clipSettings(track: track.id, region: first))
        #expect(session.selection == 150..<300)

        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TrackDialogView(session: session, dialog: presentation)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 360, height: 360))
        let content = try #require(window.contentView)
        func control(_ label: String, action: String) throws -> InterfaceShortcuts.Action {
            content.layoutSubtreeIfNeeded()
            return try #require(InterfaceShortcuts().controls(in: window).first {
                ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › \(label) — \(action)") == true
            }, "Missing Clip Settings \(label) control")
        }
        try #require(try control("clip.gain", action: "Focus").perform())
        let field = try #require(window.firstResponder as? NSTextView)
        // Leaving a numeric field should not trigger a pending spell check
        // or let data detectors reinterpret a gain or frame position.
        #expect(field.enabledTextCheckingTypes == 0)
        field.insertText("25", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await Task.yield()
        #expect(try !control("Apply", action: "Activate").perform())
        try captureQualityWindow(window, name: "clip-settings-invalid-compact-light", appearance: .aqua)
        field.insertText("-6", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await Task.yield()
        try captureQualityWindow(window, name: "clip-settings-valid-compact-dark", appearance: .darkAqua)
        // A 420-point height would crop both buttons in an offscreen host.
        // Exercise the expanded layout above the sheet's minimum height.
        window.setContentSize(NSSize(width: 620, height: 580))
        try captureQualityWindow(window, name: "clip-settings-valid-large-light", appearance: .aqua)

        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        undo.beginUndoGrouping()
        let applied = try control("Apply", action: "Activate").perform()
        undo.endUndoGrouping()
        try #require(applied)
        #expect(session.project.tracks[0].regions[0].gainDB == -6)
        #expect(session.project.tracks[0].regions[1] == second)
        #expect(session.project.tracks[0].gainDB == 0 && session.selection == 150..<300)
        session.trackDialog = nil
        try await captureTimeline(session)
        undo.undo()
        #expect(session.project.tracks[0].regions == [first, second] && !undo.canUndo)
        session.busy = true
        #expect(!session.canPerform(.clipSettings))
        #expect(lane.accessibilityCustomActions()?.contains { $0.name == EditorCommand.clipSettings.title } == false)
    }

    @MainActor private func captureTimeline(_ session: TimelineSession) async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimelineView(session: session)
            .defaultAppStorage(session.defaults).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        func findLane(_ view: NSView) -> LaneResponder? {
            (view as? LaneResponder) ?? view.subviews.lazy.compactMap(findLane).first
        }
        for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (1_728, 1_117, .darkAqua)] {
            window.setContentSize(NSSize(width: width, height: height))
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            let lane = try #require(findLane(content))
            func clipsAreDrawn() throws -> Bool {
                let bounds = content.convert(lane.bounds, from: lane)
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: bounds))
                content.cacheDisplay(in: bounds, to: bitmap)
                let y = bitmap.pixelsHigh / 4
                let clip = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 8, y: y)?.usingColorSpace(.sRGB))
                let gap = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB))
                return abs(clip.greenComponent - gap.greenComponent) + abs(clip.redComponent - gap.redComponent) > 0.04
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while try !clipsAreDrawn(), ContinuousClock.now < deadline { await Task.yield() }
            #expect(try clipsAreDrawn())
            try captureQualityWindow(window, name: "clip-gain-timeline-\(width)", appearance: appearance)
        }
    }
}
