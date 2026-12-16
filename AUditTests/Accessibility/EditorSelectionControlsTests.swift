import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct EditorSelectionControlsTests {
    @Test func displayCommandsKeepTransportAndSelectionVisibilityIndependent() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let editor = try waveform(defaults: defaults)
        let project = TimelineSession(speech: speech(defaults), defaults: defaults)
        defer { editor.close(); project.close() }
        let sound = SelectionEndsTarget.waveform(editor), timeline = SelectionEndsTarget.project(project)
        #expect(sound.windowControlIsVisible(.toggleSelectionControls))
        #expect(sound.windowControlIsVisible(.toggleTransportControls))

        // Trigger the change in the waveform and check it through the project target too. The preference
        // should propagate without changing the separate transport visibility setting.
        editor.perform(.toggleSelectionControls)
        #expect(!timeline.windowControlIsVisible(.toggleSelectionControls))
        #expect(sound.windowControlIsVisible(.toggleTransportControls))
        #expect(project.perform(.toggleTransportControls))
        #expect(!sound.windowControlIsVisible(.toggleTransportControls))

        defaults.set("hidden", forKey: "transportLayout")
        editor.perform(.toggleTransportControls)
        #expect(sound.windowControlIsVisible(.toggleTransportControls))
        #expect(timeline.windowControlIsVisible(.toggleTransportControls))
        #expect(defaults.string(forKey: "transportLayout") == "bottom")
    }

    @Test func comparisonControlsUseTheSameStableActionInAnEditorAndSheet() {
        let target = ShortcutTarget(kind: "control", context: EditComparisonView.scope,
                                    name: "compareEdit.original", action: "Activate")
        #expect(EditComparisonView.shortcutTargets.contains(target))
        #expect(target.routesInScope("Waveform"))
        #expect(target.routesInScope("Multitrack"))
        #expect(target.routesInScope(EditComparisonView.scope))
        #expect(!target.routesInScope("Audio Analysis"))
    }

    @Test func waveformSeparatesTransportAndSelectionControlsForAccessibility() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        let editor = try waveform(defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: suite) }
        editor.select(1_000..<2_500)
        let view = EditorView(session: editor)
            .defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(.init(width: 420, height: 320))
        window.contentView?.layoutSubtreeIfNeeded()

        let strip = try #require(element("editor.selectionControls", in: window))
        #expect(element(EditorCommand.previewCut.rawValue, in: strip) != nil)
        let transport = try #require(element("editor.transportControls", in: window))
        #expect(element("play.fill", in: transport) != nil)
        #expect(!window.isVisible)
        try captureQualityWindow(window, name: "waveform-selection-controls", appearance: .aqua)
    }

    @Test func bracketsAndSpokenLengthFollowTheSameRouteInBothEditors() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        let editor = try waveform(defaults: defaults)
        let project = TimelineSession(speech: speech(defaults), defaults: defaults)
        defer { editor.close(); project.close(); defaults.removePersistentDomain(forName: domain) }
        let asset = UUID()
        let clip = TimelineRegion(asset: asset, name: "Music", start: 0, source: 0..<8000)
        project.load(.init(sampleRate: 8000, tracks: [TimelineTrack(name: "Music", regions: [clip])], assets: [asset: editor.clip]))

        for target in [SelectionEndsTarget.waveform(editor), .project(project)] {
            let content: AnyView
            switch target {
            case .waveform: content = AnyView(EditorView(session: editor))
            case .project: content = AnyView(TimelineView(session: project))
            }
            let view = content.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
            window.isReleasedWhenClosed = false
            defer { window.close() }
            for size in [NSSize(width: 420, height: 320), NSSize(width: 1220, height: 720)] {
                window.setContentSize(size)
                window.contentView?.layoutSubtreeIfNeeded()
                let transport = try #require(element("editor.transportControls", in: window))
                let strip = try #require(element("editor.selectionControls", in: window))
                let start = try #require(element(EditorCommand.markStart.title, in: transport))
                let finish = try #require(element(EditorCommand.markFinish.title, in: transport))
                let length = try #require(element(EditorCommand.readLength.rawValue, in: strip))
                editor.seek(to: 1000)
                project.seek(1000)
                try #require(AUditActivateControl(start, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
                editor.seek(to: 4000)
                project.seek(4000)
                try #require(AUditActivateControl(finish, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
                #expect(target.selection == 1000..<4000)
                #expect(AUditActivateControl(length, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
            }
        }
    }

    @Test func editComparisonRendersBesideTheWaveformInAWideWindow() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let editor = try waveform(defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: suite) }
        editor.select(2_500..<4_800)
        editor.perform(.compareEdit)
        let view = EditorView(session: editor)
            .defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(.init(width: 1_140, height: 700))
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline && element("compareEdit.proposed", in: window) == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(element("compareEdit.proposed", in: window) != nil)
        #expect(element("compareEdit.apply", in: window) != nil)
        let proposed = ShortcutTarget(kind: "control", context: EditComparisonView.scope, name: "compareEdit.proposed", action: "Activate")
        let actions = InterfaceShortcuts().controls(in: window)
        #expect(actions.contains { $0.target == proposed })
        #expect(window.attachedSheet == nil && !window.isVisible)
        try captureQualityWindow(window, name: "waveform-compare-edit", appearance: .darkAqua)

        let apply = ShortcutTarget(kind: "control", context: EditComparisonView.scope, name: "compareEdit.apply", action: "Activate")
        let applyAction = try #require(actions.first { $0.target == apply })
        #expect(applyAction.perform())
        #expect(editor.clip.frameCount == 5_700)
        #expect(!editor.showsEditComparison)
    }

    @Test func startingTheMainTransportStopsAnEditAudition() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let source = try AudioClip(samples: [Array(repeating: 0.25, count: 4_000)], sampleRate: 8_000)
        let transport = SilentPlayback()
        let editor = EditorSession(clip: source, displayName: "Edit audition", speech: speech(defaults),
                                   defaults: defaults, audio: transport)
        defer { editor.close(); defaults.removePersistentDomain(forName: suite) }
        let preview = SilentPlayback()
        let audition = AuditionPlayback(preview)
        try EditAuditions.shared.start(source, with: audition, for: editor)
        #expect(preview.isRunning)
        #expect(editor.canPerform(.stop))

        editor.perform(.play)

        #expect(!preview.isRunning)
        #expect(transport.isRunning)
    }

    private func waveform(defaults: UserDefaults) throws -> EditorSession {
        let clip = try AudioClip(samples: [(0..<8_000).map { Float(sin(Double($0) * 0.025 + 2 * sin(Double($0) * 0.001)) * 0.65) }], sampleRate: 8_000)
        return EditorSession(clip: clip, displayName: "Selection controls", speech: speech(defaults), defaults: defaults)
    }

    private func speech(_ defaults: UserDefaults) -> EditorSpeech {
        EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }

    private func element(_ id: String, in root: AnyObject) -> AnyObject? {
        var visited: [ObjectIdentifier: AnyObject] = [:]
        func find(_ item: AnyObject) -> AnyObject? {
            let key = ObjectIdentifier(item)
            guard visited[key] == nil else { return nil }
            visited[key] = item
            if AUditControlString(item, "AXIdentifier") == id { return item }
            for child in AUditControlChildren(item) {
                if let match = find(child as AnyObject) { return match }
            }
            return nil
        }
        return find(root)
    }
}

extension EditorSelectionControlsTests {
    @Test func practiceSoundShowsBothTransportLayoutsAndTheBracketControls() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let editor = EditorSession(clip: try await KeyboardPractice.sound(), displayName: "audit-demo.wav",
                                   speech: speech(defaults), defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        let view = EditorView(session: editor).defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 960, height: 500))
        // Both the overview and the editor draw asynchronously. Confirm
        // mint sample peaks in each lane before capturing the manual.
        let viewToDraw = try #require(window.contentView)
        func waitForSamples() async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                await Task.yield()
                viewToDraw.layoutSubtreeIfNeeded()
                let rect = viewToDraw.bounds
                let bitmap = try #require(viewToDraw.bitmapImageRepForCachingDisplay(in: rect))
                viewToDraw.cacheDisplay(in: rect, to: bitmap)
                func hasPeaks(_ rows: Range<Int>) -> Bool {
                    for y in rows {
                        for x in stride(from: 20, to: 940, by: 16) {
                            let colour = bitmap.colorAt(x: x * bitmap.pixelsWide / 960, y: y * bitmap.pixelsHigh / 500)?.usingColorSpace(.sRGB)
                            if let colour, colour.greenComponent > 0.5, colour.greenComponent > colour.redComponent + 0.16,
                               colour.greenComponent > colour.blueComponent { return true }
                        }
                    }
                    return false
                }
                if hasPeaks(140..<158), hasPeaks(275..<294), hasPeaks(370..<379) { return }
            }
            throw AudioEditError.unreadableAudio
        }
        editor.select(0..<editor.clip.frameCount)
        try await waitForSamples()
        try captureQualityWindow(window, name: "waveform", appearance: .aqua)
        editor.select(96_000..<192_000)
        editor.seek(to: 124_000)
        await Task.yield()
        try captureQualityWindow(window, name: "editor-overview", appearance: .aqua)
        editor.setVisibleRange(72_000..<230_000)
        try await waitForSamples()
        try captureQualityWindow(window, name: "waveform-navigation", appearance: .darkAqua)
        editor.setPreviewRange(161_000..<224_000)
        await Task.yield()
        try captureQualityWindow(window, name: "preview-range", appearance: .aqua)
    }
}

extension EditorSelectionControlsTests {
    @Test func reviewOfPartialDeletePredictsSilenceOnOneSideWithoutTouchingSelection() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = try AudioClip(samples: [[1, 2, 3, 4], [-1, -2, -3, -4]], sampleRate: 48_000)
        let editor = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech(defaults), defaults: defaults)
        defer { editor.close() }
        editor.select(1..<3)
        editor.setChannelScope(IndexSet(integer: 0))
        let detail = EditTargetReview(.waveform(editor))
        #expect(detail.affected == "Left channel" && detail.excluded == "Right channel")
        #expect(detail.resultingFrames == 4 && detail.consequence.contains("2 silent frames"))
        try inspectEditSheet(EditTargetSheet(target: .waveform(editor)) { _ in }, "edit-target", 550, 558)
        #expect(editor.selection == 1..<3 && editor.selectedChannels == [0])
        let result = try ChannelEditing.replacing(in: clip, channels: [0], range: 1..<3, with:
            AudioClip.silence(frames: 0, sampleRate: 48_000, channels: 1))
        #expect(result.frameCount == detail.resultingFrames)
        #expect(result.samples(channel: 0, in: 0..<4) == [1, 4, 0, 0])
        #expect(result.samples(channel: 1, in: 0..<4) == [-1, -2, -3, -4])
        editor.setChannelScope(nil)
        #expect(EditTargetReview(.waveform(editor)).resultingFrames == 2)
    }

    @Test func lockedTrackOnlyBlocksReviewsThatIncludeIt() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let editor = TimelineSession(speech: speech(defaults), defaults: defaults)
        defer { editor.close() }
        let id = UUID()
        let clip = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 2)
        let music = TimelineTrack(name: "Music", regions: [.init(asset: id, name: "Verse", start: 0, source: 0..<48_000)])
        var guide = TimelineTrack(name: "Guide", retainedEnd: 36_000)
        guide.locked = true
        editor.load(TimelineProject(tracks: [music, guide], assets: [id: clip]))
        editor.selectedTracks = [music.id]
        editor.selection = 12_000..<36_000
        let target = SelectionEndsTarget.project(editor)
        let detail = EditTargetReview(target)
        #expect(detail.resultingFrames == 36_000 && detail.excluded.contains("Guide (locked)"))
        let all = EditTargetReview(target, allTracks: true)
        #expect(all.resultingFrames == nil && all.consequence.contains("Guide (locked)"))
        try inspectEditSheet(EditTargetSheet(target: target) { _ in }, "project-target", 550, 558)
        #expect(editor.selectedTracks == [music.id] && editor.selection == 12_000..<36_000)
        #expect(editor.deleteRange(all: false, action: "Delete"))
        #expect(editor.duration == detail.resultingFrames)
    }
}
