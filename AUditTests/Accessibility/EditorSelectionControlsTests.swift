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

    @Test func waveformSeparatesTransportAndSelectionControlsForAccessibility() async throws {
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
        let readout = try #require(element("editor.timeReadout", in: window))
        let order = navigationOrder(in: readout)
        let sequence = ["playheadPosition", "editor.duration", "selectionReadout", "readLength", "editTarget.show",
                        "meter.reset.source.0"]
        #expect(order.filter(sequence.contains) == sequence)
        #expect(!window.isVisible)
        try await waitForSamples(in: window, channels: editor.clip.channelCount)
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
                let start = try #require(element(EditorCommand.markStart.title, in: transport))
                let finish = try #require(element(EditorCommand.markFinish.title, in: transport))
                editor.seek(to: 1000)
                project.seek(1000)
                try #require(AUditActivateControl(start, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
                editor.seek(to: 4000)
                project.seek(4000)
                try #require(AUditActivateControl(finish, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
                #expect(target.selection == 1000..<4000)
                window.contentView?.layoutSubtreeIfNeeded()
                let status = try #require(element("editor.timeReadout", in: window))
                let length = try #require(element(EditorCommand.readLength.rawValue, in: status))
                #expect(element("editTarget.show", in: status) != nil)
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

    private func navigationOrder(in readout: AnyObject) -> [String] {
        // SwiftUI's raw children follow the view hierarchy. Inspect
        // the navigation order AppKit supplies to assistive technology.
        let selector = #selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder)
        let children = (readout as? NSObject).flatMap {
            $0.responds(to: selector) ? $0.perform(selector)?.takeUnretainedValue() as? [Any] : nil
        }
        return (children ?? AUditControlChildren(readout)).map { AUditControlString($0, "AXIdentifier") }
    }

    private func reading(_ control: AnyObject) -> String {
        // SwiftUI exposes button values through the modern selector.
        // AppKit controls can still supply the legacy attribute instead.
        let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
        return (control as? NSObject).flatMap {
            $0.responds(to: selector) ? $0.perform(selector)?.takeUnretainedValue() as? String : nil
        } ?? AUditControlString(control, "AXValue")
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
    private func waitForSamples(in window: NSWindow, channels: Int) async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let viewToDraw = try #require(window.contentView)
        // Both the overview and the editor draw asynchronously. Confirm
        // mint sample peaks in each lane before capturing the manual.
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            await Task.yield()
            viewToDraw.layoutSubtreeIfNeeded()
            // Locate the rendered plots instead of relying on offsets
            // from a particular transport or toolbar arrangement.
            func plots(_ root: NSView) -> [WaveformInput] {
                if let input = root as? WaveformInput { return [input] }
                return root.subviews.flatMap(plots)
            }
            func hasSamples(_ input: WaveformInput) throws -> Bool {
                let area = input.convert(input.bounds, to: viewToDraw)
                guard area.height > 1, area.width > 1 else { return false }
                let bitmap = try #require(viewToDraw.bitmapImageRepForCachingDisplay(in: area))
                viewToDraw.cacheDisplay(in: area, to: bitmap)
                let lanes = input.overview ? 1 : channels
                let height = bitmap.pixelsHigh / lanes
                for lane in 0..<lanes {
                    let rows = (height * lane + height / 5)..<(height * lane + 4 * height / 5)
                    let drawn = stride(from: 4, to: bitmap.pixelsWide, by: 16).contains { x in
                        rows.contains { y in
                            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                            return c.greenComponent > 0.5 && c.greenComponent > c.redComponent + 0.16 && c.greenComponent > c.blueComponent
                        }
                    }
                    if !drawn { return false }
                }
                return true
            }
            let inputs = plots(viewToDraw)
            if inputs.contains(where: \.overview), inputs.contains(where: { !$0.overview }),
               try inputs.allSatisfy(hasSamples) { return }
        }
        Issue.record("The waveform or overview did not finish drawing the FM notes.")
    }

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
        editor.select(0..<editor.clip.frameCount)
        try await waitForSamples(in: window, channels: editor.clip.channelCount)
        try captureQualityWindow(window, name: "waveform", appearance: .aqua)
        // The keyboard practice sound has one note per second. Show
        // precisely the fourth note in the manual's cut walkthrough.
        let second = Int(editor.clip.sampleRate)
        editor.select(3 * second..<4 * second)
        editor.seek(to: 3 * second)
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "trim-cut", appearance: .aqua)
        editor.select(96_000..<192_000)
        editor.seek(to: 124_000)
        await Task.yield()
        try captureQualityWindow(window, name: "editor-overview", appearance: .aqua)
        editor.setChannelScope(IndexSet(integer: 0))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "stereo-channel", appearance: .aqua)
        editor.setChannelScope(nil)
        editor.setVisibleRange(72_000..<230_000)
        try await waitForSamples(in: window, channels: editor.clip.channelCount)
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
        editor.perform(.selectionDetails)
        try inspectEditSheet(ProjectInspector(target: .waveform(editor)).defaultAppStorage(defaults), "edit-target", 350, 660)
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
        editor.perform(.selectionDetails)
        try inspectEditSheet(ProjectInspector(target: target).defaultAppStorage(defaults), "project-target", 350, 700)
        #expect(editor.selectedTracks == [music.id] && editor.selection == 12_000..<36_000)
        #expect(editor.deleteRange(all: false, action: "Delete"))
        #expect(editor.duration == detail.resultingFrames)
    }
}

extension EditorSelectionControlsTests {
    @Test func compactSelectionMenuPreservesDirectReviewShortcuts() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let session = try waveform(defaults: defaults)
        let document = SoundDocument()
        document.waveform = session
        let window = DocumentWindow(contentRect: .init(x: 0, y: 0, width: 420, height: 320),
                                    styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.display(EditorView(session: session).defaultAppStorage(defaults), speech: session.speech, waveform: true)
        document.addWindowController(.init(window: window))
        defer { document.close(); defaults.removePersistentDomain(forName: domain) }
        window.setContentSize(.init(width: 420, height: 320))
        let actions = InterfaceShortcuts()
        func controls() -> [InterfaceShortcuts.Action] {
            window.contentView?.layoutSubtreeIfNeeded()
            return actions.controls(in: window)
        }
        func control(_ name: String) -> ShortcutTarget {
            .init(kind: "control", context: "Waveform", name: name, action: "Activate")
        }
        session.select(0..<0)
        await Task.yield()
        let snapshot = controls()
        #expect(InterfaceShortcuts.match([control("editTarget.details")], in: snapshot)?.enabled == true)
        #expect(InterfaceShortcuts.match([control("editTarget.selection")], in: snapshot)?.enabled == true)
        #expect(element(EditorCommand.previewCut.rawValue, in: window) == nil)

        // These were independent buttons before they moved into Selection.
        let compare = control("editor.selectionControls › compareEdit")
        let draw = control("editor.selectionControls › togglePreviewRangeTool")
        #expect(InterfaceShortcuts.match([compare], in: snapshot)?.enabled == false)
        session.select(1_000..<3_000)
        await Task.yield()
        let selected = controls()
        #expect(element(EditorCommand.previewCut.rawValue, in: window) != nil)
        let oldComparison = try #require(InterfaceShortcuts.match([compare], in: selected))
        #expect(oldComparison.enabled)
        let activate = try #require(InterfaceShortcuts.match([draw], in: selected))
        try #require(activate.enabled && activate.perform())
        #expect(session.navigation.isPreviewRangeToolActive)
        await Task.yield()
        let toggle = try #require(InterfaceShortcuts.match([draw], in: controls()))
        try #require(toggle.enabled && toggle.perform())
        #expect(!session.navigation.isPreviewRangeToolActive)
        #expect(session.selection == 1_000..<3_000)
        // Revalidate before starting work even if accessibility still holds
        // the action from a previous selection.
        session.select(1_000..<1_000)
        #expect(!oldComparison.perform())
        #expect(!session.showsEditComparison && !window.isVisible && !window.isKeyWindow)
    }

    @Test func multichannelPickerKeepsItsShortcutAcrossChannelChangesAndNarrowLayouts() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "showSelectionControls")
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        let clip = try AudioClip.silence(frames: 8_000, sampleRate: 8_000, channels: 14)
        let session = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech(defaults),
                                    defaults: defaults, audio: SilentPlayback())
        let document = SoundDocument()
        document.waveform = session
        let window = DocumentWindow(contentRect: .init(x: 0, y: 0, width: 420, height: 320),
                                    styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.display(EditorView(session: session).defaultAppStorage(defaults), speech: session.speech, waveform: true)
        document.addWindowController(.init(window: window))
        defer { document.close(); defaults.removePersistentDomain(forName: domain) }
        let identifier = "waveform.editChannels"
        let picker = ShortcutTarget(kind: "control", context: "Waveform", name: identifier, action: "Activate")
        #expect(EditTargetSheet.targets.contains(picker))
        for width in [420, 1080] {
            session.setChannelScope(IndexSet(0..<(width == 420 ? 12 : 6)))
            window.setContentSize(.init(width: width, height: 320))
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            let old = ShortcutTarget(kind: "control", context: "Waveform", name: session.channelSummary, action: "Activate")
            let control = try #require(element(identifier, in: window))
            #expect(reading(control) == session.channelSummary)
            let actions = InterfaceShortcuts().controls(in: window)
            #expect(InterfaceShortcuts.match([picker], in: actions)?.enabled == true)
            #expect(InterfaceShortcuts.match([old], in: actions)?.target == picker)
        }
        #expect(!window.isVisible)
    }

    @Test func projectPathPrioritisesWarningsAndKeepsRoutingInDetails() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let session = TimelineSession(speech: speech(defaults), defaults: defaults, transport: SilentTimelinePlayback())
        defer { session.close(); defaults.removePersistentDomain(forName: domain) }
        let inventory = RecordingPathInventory(inputs: [], outputs: [], system: 0,
                                              destination: URL(filePath: "/Takes"), bytes: nil)
        var path = RecordingPathView(targets: [], rate: 48_000, defaults: defaults, session: session, preview: inventory)
        let pending = RecordingPathSummary(headline: "Checking recording path…", awaitingInventory: true)
        #expect(path.headline(pending) == pending.headline)
        var report = RecordingPathSummary(headline: "Interface 1 · Ch 1", duration: 120)
        #expect(path.headline(report) == "Recording path · " + RecordingPathSummary.time(120) + " left")
        report.warning = "Monitoring will be off."
        #expect(path.headline(report) == report.warning)
        report.problem = "Choose an input."
        #expect(path.headline(report) == report.problem)
        path.active = RecordingReadings(written: 5, remaining: 115)
        let live = path.headline(RecordingPathSummary())
        #expect(live.contains(RecordingPathSummary.time(5)) && live.contains(RecordingPathSummary.time(115)))
        path.active?.interruption = "Input disconnected."
        #expect(path.headline(report) == "Input disconnected.")
    }

    @Test func masterOverloadAndClocksRemainVisibleWhenProjectMenusAreHidden() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "layout.projectControls")
        defaults.set(false, forKey: "showSelectionControls")
        defaults.set(false, forKey: "showEditorTransport")
        let session = TimelineSession(speech: speech(defaults), defaults: defaults, transport: SilentTimelinePlayback())
        let track = TimelineTrack(name: "Voice", format: .mono)
        session.load(.init(tracks: [track], assets: [:]))
        let document = TimelineDocument()
        document.attach(session)
        let window = DocumentWindow(contentRect: .init(x: 0, y: 0, width: 420, height: 320),
                                    styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.display(TimelineView(session: session).defaultAppStorage(defaults), speech: session.speech, waveform: false)
        document.addWindowController(.init(window: window))
        defer { document.close(); defaults.removePersistentDomain(forName: domain) }
        window.setContentSize(.init(width: 420, height: 320))
        session.playbackPeakHold.update(.init(master: [1.2, 0.8], masterOverloads: [0]), at: 1, profiles: .init())
        session.playbackPeakHold.stop()
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(element("editor.transportControls", in: window) == nil)
        #expect(element("editor.selectionControls", in: window) == nil)
        #expect(element("playheadPosition", in: window) != nil)
        #expect(element("Edit selected time range", in: window) != nil)
        let meter = try #require(element("meter.reset.master.0", in: window))
        try captureQualityWindow(window, name: "project-menus-hidden", appearance: .accessibilityHighContrastAqua)
        #expect(AUditActivateControl(meter, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(session.playbackPeakHold.master[0] == nil)
        #expect(!window.isVisible)
    }
}

extension EditorSelectionControlsTests {
    @Test func oldMixShortcutCopiesOnlyMixCommandsAndPreservesTheirTargets() throws {
        let bar = NSMenu()
        let original = NSMenuItem()
        for (title, command) in [("Effects", EditorCommand.editMasterChain), ("Tracks", .checkProjectPlugins), ("File", .exportSound)] {
            let menu = NSMenu(title: title)
            let parent = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            parent.submenu = menu
            let entry = menu.addItem(withTitle: command.title, action: nil, keyEquivalent: "")
            entry.representedObject = command.rawValue
            entry.target = original
            menu.addItem(withTitle: "Other", action: nil, keyEquivalent: "")
            if title == "Tracks" {
                let gain = menu.addItem(withTitle: "Master Gain", action: nil, keyEquivalent: "")
                let levels = NSMenu(title: gain.title)
                gain.submenu = levels
                levels.addItem(withTitle: "6 dB", action: nil, keyEquivalent: "")
            }
        }
        let menu = try #require(SelectionActionAliases.mixMenu(in: bar))
        #expect(menu.items.map(\.title) == [EditorCommand.editMasterChain.title, "Master Gain",
                                          EditorCommand.checkProjectPlugins.title, EditorCommand.exportSound.title])
        #expect(menu.items.first?.target === original)
        #expect(menu.item(withTitle: "Master Gain")?.submenu?.items.first?.title == "6 dB")
        #expect(bar.item(withTitle: "Tracks")?.submenu?.items.count == 3)
    }
}

extension EditorSelectionControlsTests {
    @Test func hiddenFieldLabelsSupplyOneAccessibleName() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        // A form can show one row label alongside two controls. Check
        // the name of each editable field separately from the row.
        func check(_ view: some View, _ expected: [String: String]) async throws {
            let controller = ShortcutSurface.hosting(view.defaultAppStorage(defaults), sizing: [])
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(.init(width: 700, height: 720))
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            for (id, title) in expected {
                let control = try #require(element(id, in: window), "Missing \(id)")
                #expect(AUditControlString(control, "AXDescription") == title, "Name of \(id)")
            }
            #expect(!window.isVisible)
        }
        let route = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        let input = InputChoice(id: .system, name: "Mac audio", channels: 2, rate: 48_000)
        try await check(RecordingInputFields(route: .constant(route), choices: [input]),
                        ["Input": "Input", "First channel": "Channels"])
        try await check(TransportSettings(), ["rewindSpeed": "Rewind speed", "fastForwardSpeed": "Fast-forward speed"])
        try await check(Form { FadeSettings() }.formStyle(.grouped),
                        ["fade.in": "Fade in (seconds)", "fade.logIn": "Fade in curve",
                         "fade.timelineOverlap": "Crossfade at Cut (seconds)", "fade.timelinePower": "Crossfade at Cut curve"])
        let editor = try waveform(defaults: defaults)
        defer { editor.close() }
        try await check(CrossfadeSheet(session: editor), ["Overlap in seconds": "Overlap in seconds"])
    }

    @Test func readingButtonsDoNotRepeatTheirValueAsAHint() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let editor = try waveform(defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: domain) }
        editor.select(1_000..<2_000)
        let view = EditorView(session: editor).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 960, height: 540))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()

        // Help tags are enabled. Editing instructions should be present,
        // while hover descriptions of the current reading are redundant.
        let selection = try #require(element("selectionReadout", in: window))
        #expect(!AUditControlString(selection, "AXHelp").isEmpty)
        for id in ["readLength", "editTarget.show", "specifyZoom"] {
            let button = try #require(element(id, in: window))
            let value = reading(button)
            #expect(!value.isEmpty)
            #expect(AUditControlString(button, "AXHelp").isEmpty)
            #expect(HelpTags.text(for: button).contains(value))
        }
        #expect(!window.isVisible)
    }

    @Test func auditionGroupAppearsOnlyWhenItContainsControls() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let editor = try waveform(defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: domain) }
        let content = EditorView(session: editor).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 440, height: 330))
        func group() async -> AnyObject? {
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            return element("editor.selectionControls", in: window)
        }

        // Empty and deliberately hidden selections must not leave an
        // empty group between Record and the waveform options.
        editor.select(0..<0)
        #expect(await group() == nil)
        editor.select(1_000..<2_000)
        let auditions = try #require(await group())
        #expect(element(EditorCommand.playSelection.rawValue, in: auditions) != nil)
        editor.perform(.toggleSelectionControls)
        #expect(await group() == nil)

        // Even then, keep the active tool accessible so it can be
        // switched off without a mouse or a keyboard assignment.
        editor.select(0..<0)
        editor.perform(.togglePreviewRangeTool)
        let active = try #require(await group())
        let toggle = try #require(element(EditorCommand.togglePreviewRangeTool.rawValue, in: active))
        try #require(AUditActivateControl(toggle, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(await group() == nil)
        #expect(!editor.navigation.isPreviewRangeToolActive && !window.isVisible)
    }

    @Test func dayLongProjectKeepsBothMeterResetsWithinTheMinimumEditor() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        let session = TimelineSession(speech: speech(defaults), defaults: defaults, transport: SilentTimelinePlayback())
        defer { session.close(); defaults.removePersistentDomain(forName: domain) }
        // A single clip at the far end exercises the full clock without
        // generating 24 hours of audio or allocating a day of silence.
        let frame = 24 * 3_600 * 48_000
        let audio = try AudioClip(samples: [[0.25, -0.75, 0.5]], sampleRate: 48_000)
        let id = UUID()
        let track = TimelineTrack(name: "Guest", regions: [.init(asset: id, name: "Marker", start: frame, source: 0..<3)])
        session.load(.init(sampleRate: 48_000, tracks: [track], assets: [id: audio]))
        session.position = frame
        session.selection = (frame - 96_000)..<frame
        session.masterLevels = [1.1, 0.00001]
        session.playbackPeakHold.update(.init(master: session.masterLevels, masterOverloads: [0]), at: 1, profiles: .init())
        let view = TimelineView(session: session).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view, sizing: []))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        for width in [420, 760, 1_350] {
            window.setContentSize(.init(width: CGFloat(width), height: 320))
            await Task.yield()
            content.layoutSubtreeIfNeeded()
            let frame = window.convertToScreen(content.convert(content.bounds, to: nil))
            let readout = try #require(element("editor.timeReadout", in: window))
            let order = navigationOrder(in: readout)
            let sequence = ["playheadPosition", "editor.duration", "Edit selected time range",
                            "readLength", "editTarget.show", "Master left", "Master right"]
            #expect(order.filter(sequence.contains) == sequence, "Unexpected reading order at \(width): \(order)")
            let bounds = AUditControlFrame(readout)
            #expect(frame.contains(bounds))
            for id in ["editor.duration", "meter.reset.master.0", "meter.reset.master.1", "playheadPosition", "editTarget.show"] {
                let item = try #require(element(id, in: readout))
                let rect = AUditControlFrame(item)
                #expect(!rect.isEmpty && frame.contains(rect), "\(id) at \(rect) in \(frame)")
            }
            try captureQualityWindow(window, name: "project-clock-\(width)", appearance: .darkAqua)
        }
        #expect(!window.isVisible)
    }
}
