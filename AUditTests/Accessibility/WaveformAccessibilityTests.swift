import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct WaveformAccessibilityTests {
    @Test(arguments: [false, true])
    func waveformGroupsExposeNavigableMeasurementsAtTheirOwnScale(overview: Bool) async throws {
        let clip = try AudioClip(samples: [[0, 0.25, 0.5, 0, 0], [0, 0, 0, -1, 0]], sampleRate: 8)
        let suite = "WaveformAccessibilityTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("frames", forKey: "spokenTimeUnits")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: clip, displayName: "Waveform", speech: speech, defaults: defaults)
        defer { session.close() }
        session.select(1..<3)
        session.setVisibleRange(1..<3)
        session.seek(to: 2)
        // The overview includes the right-channel peak beyond the selected frames. Use the full file only for
        // that view so a shared measurement range cannot satisfy both parameter cases.
        let region = overview ? 0..<5 : session.visibleRange
        let peaks = try await WaveformPeaks.build(clip: clip, range: region, width: 2)
        let host = NSHostingView(rootView: WaveformPointer(session: session, overview: overview, signals: peaks.signals)
            .defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 320, height: 90),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let view = try #require(accessible(WaveformInput.self, in: window))
        #expect(view.accessibilityRole() == .group)
        let children = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        let values = children.compactMap { $0.accessibilityValue() as? String }
        #expect(!children.isEmpty)
        #expect(children.allSatisfy {
            $0.isAccessibilityElement() && $0.accessibilityRole() == .staticText && ($0.accessibilityParent() as? NSView) === view
        })
        #expect(children.allSatisfy { $0.accessibilityFrameInParentSpace().width > 0 })
        #expect(values.contains("Visible range, 1 frame to 3 frames."))
        if overview {
            #expect(values.contains("Duration, 5 frames. Stereo, 8 hertz."))
            #expect(values.contains("Right peak, 0.0 dBFS at 3 frames."))
            #expect(values.contains("First sample above −60 dBFS at 1 frame. Last at 3 frames."))
        } else {
            #expect(values.contains("Selection, 1 frame to 3 frames. Length, 2 frames."))
            #expect(values.contains("Playhead, 2 frames."))
            #expect(values.contains("Right, digital silence."))
            #expect(values.contains("First sample above −60 dBFS at 1 frame. Last at 2 frames."))
            let playhead = try #require(children.first { $0.accessibilityIdentifier() == "waveformEditor.position" })
            session.seek(to: 3)
            host.layoutSubtreeIfNeeded()
            #expect(playhead.accessibilityValue() as? String == "Playhead, 3 frames.")
            #expect(view.accessibilityCustomActions()?.contains { $0.name == EditorCommand.readPosition.title } == true)
        }
    }

    @Test func emptyAndUnmeasurableAudioHaveDistinctDescriptions() async throws {
        let view = WaveformInput()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let empty = EditorSession(clip: .empty, displayName: "Empty", speech: speech, defaults: defaults)
        let clip = try AudioClip(samples: [[.nan, -.infinity, 0.0001]], sampleRate: 8)
        let session = EditorSession(clip: clip, displayName: "Quiet", speech: speech, defaults: defaults)
        defer { empty.close(); session.close() }
        view.waveformAccessibility.update(view, session: empty, overview: false, units: "seconds", signals: nil)
        let children = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(children.first?.accessibilityValue() as? String == "Empty sound. No audio frames.")
        let peaks = try await WaveformPeaks.build(clip: clip, range: 0..<3, width: 1)
        view.waveformAccessibility.update(view, session: session, overview: false, units: "seconds", signals: peaks.signals)
        let fields = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        let values = fields.compactMap { $0.accessibilityValue() as? String }
        #expect(values.contains("No finite samples above −60 dBFS. Nonfinite samples were skipped."))
        #expect(values.contains("Mono peak, -80.0 dBFS at 0.25 seconds."))
    }

    @Test func browsedFindingAppearsAndClearsWithoutChangingWaveformInput() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // Use a fixed stereo waveform while findings are browsed and cleared. The changing highlight belongs
        // to the analysis overlay and should leave the waveform input and its editing state available.
        let samples = (0..<1000).map { Float(0.6 * sin(Double($0) * 0.08)) }
        let clip = try AudioClip(samples: [samples, samples.map { $0 * 0.55 }], sampleRate: 8_000)
        let editor = EditorSession(clip: clip, displayName: "Waveform",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        let document = SoundDocument()
        document.waveform = editor
        defer { document.close() }
        let model = AnalysisWindows.model(document)
        model.channel = 0
        model.synchronize()
        model.editCaptions([.init(kind: .transcript, range: 300..<650, text: "First passage"),
                            .init(kind: .transcript, range: 820..<821, text: "Single frame")])
        model.kind = .transcript
        editor.select(100..<450)
        editor.seek(to: 200)
        let host = NSHostingView(rootView: WaveformPlot(session: editor).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 420, height: 180),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let input = try #require(accessible(WaveformInput.self, in: window))
        #expect(window.makeFirstResponder(input))
        func readings() -> [String] {
            (input.accessibilityChildren() as? [NSAccessibilityElement])?.compactMap { $0.accessibilityValue() as? String } ?? []
        }
        func waitForWaveform() async throws {
            host.layoutSubtreeIfNeeded()
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !readings().contains(where: { $0.hasPrefix("Left peak") }) && ContinuousClock.now < deadline {
                await Task.yield()
                host.layoutSubtreeIfNeeded()
            }
            try #require(readings().contains { $0.hasPrefix("Left peak") })
        }
        try await waitForWaveform()
        let original = readings()
        let unmarked = try markerBitmap(host)
        try #require(AnalysisWindows.perform(.toggleAnalysisPane, document: document))
        let marked = try markerBitmap(host)
        #expect(marked.tiffRepresentation != unmarked.tiffRepresentation)
        let finding = try #require(AnalysisHighlight(model: AnalysisWindows.openPaneModel(document)))
        let size = CGSize(width: 400, height: 124)
        let partial = AnalysisRangeMarker(highlight: finding, visible: 400..<800, channelRows: 2, topInset: 24)
        #expect(partial.bracket(in: size)?.boundingRect == CGRect(x: 1, y: 65, width: 249, height: 5))
        let offscreen = AnalysisRangeMarker(highlight: finding, visible: 650..<1000, channelRows: 2, topInset: 24)
        #expect(offscreen.bracket(in: size) == nil)
        #expect(readings() == original)
        #expect(window.firstResponder === input)
        #expect(host.hitTest(.init(x: host.bounds.midX, y: host.bounds.midY)) === input)
        #expect(editor.selection == 100..<450 && editor.position == 200)
        defaults.set(false, forKey: "analysis.highlightFinding")
        #expect(try markerBitmap(host).tiffRepresentation == unmarked.tiffRepresentation)
        #expect(AnalysisWindows.paneIsOpen(document))
        defaults.set(true, forKey: "analysis.highlightFinding")

        for (name, width, height, appearance) in [("compact", 420, 180, NSAppearance.Name.aqua), ("large-dark", 920, 350, .darkAqua)] {
            window.setContentSize(.init(width: width, height: height))
            try await waitForWaveform()
            try captureQualityWindow(window, name: "finding-waveform-" + name, appearance: appearance)
        }
        model.step(1)
        let point = try #require(AnalysisHighlight(model: model))
        let overview = AnalysisRangeMarker(highlight: point, visible: 0..<1000, channelRows: 1)
        let tick = try #require(overview.bracket(in: CGSize(width: 100, height: 22))?.boundingRect)
        #expect(abs(tick.midX - 82.05) < 0.001 && tick.height > 0)
        window.setContentSize(.init(width: 420, height: 180))
        try await waitForWaveform()
        let singleFrame = try markerBitmap(host)
        #expect(singleFrame.tiffRepresentation != marked.tiffRepresentation)
        try #require(AnalysisWindows.perform(.toggleAnalysisPane, document: document))
        window.appearance = NSAppearance(named: .aqua)
        let hidden = try markerBitmap(host)
        #expect(hidden.tiffRepresentation != singleFrame.tiffRepresentation)
        #expect(readings() == original)
        #expect(editor.selection == 100..<450 && editor.position == 200)
    }

    @Test func timelineFindingMarksOnlyItsSourceOrAudibleMixLanes() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let sample = (0..<1000).map { Float(0.4 * sin(Double($0) * 0.09)) }
        let audio = try AudioClip(samples: [sample, sample], sampleRate: 8_000)
        let asset = UUID()
        let guest = TimelineTrack(name: "Guest", regions: [.init(asset: asset, name: "Guest audio", start: 0, source: 0..<1000)], muted: true)
        let host = TimelineTrack(name: "Host", regions: [.init(asset: asset, name: "Host audio", start: 0, source: 0..<1000)])
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults)
        session.load(.init(sampleRate: 8_000, tracks: [host, guest], assets: [asset: audio]))
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        try #require(AnalysisWindows.perform(.toggleAnalysisPane, document: document))
        let model = try #require(AnalysisWindows.openPaneModel(document))
        model.track = nil
        model.synchronize()
        model.editCaptions([.init(kind: .transcript, range: 200..<650, text: "Guest", sourceTrack: guest.id),
                            .init(kind: .transcript, range: 650..<800, text: "Mix")])
        model.kind = .transcript
        let track = try #require(AnalysisHighlight(model: model))
        #expect(track.tracks == [guest.id] && track.range == 200..<650)
        model.step(1)
        let mix = try #require(AnalysisHighlight(model: model))
        #expect(mix.tracks == [host.id] && mix.range == 650..<800)
        #expect(session.selectedTracks == [host.id] && session.position == 0)
        let view = NSHostingView(rootView: TimelineView(session: session).defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 560, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        for (name, width, height, appearance) in [("compact", 420, 320, NSAppearance.Name.aqua), ("large-dark", 920, 560, .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(.init(width: width, height: height))
            view.layoutSubtreeIfNeeded()
            let lane = try #require(accessible(LaneResponder.self, in: window) { $0.track.id == host.id })
            let rect = lane.convert(lane.bounds, to: view)
            func hasWaveform() throws -> Bool {
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: rect))
                view.cacheDisplay(in: rect, to: bitmap)
                let columns = bitmap.pixelsWide / 5 ..< bitmap.pixelsWide / 2
                return timelineWaveformIsDrawn(bitmap, in: lane, channels: 2, columns: columns)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while try !hasWaveform() && ContinuousClock.now < deadline {
                await Task.yield()
                view.layoutSubtreeIfNeeded()
            }
            #expect(try hasWaveform())
            try captureQualityWindow(window, name: "finding-timeline-" + name, appearance: appearance)
        }
    }

    private func markerBitmap(_ view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    private func accessible<Control: NSView>(_ type: Control.Type, in root: AnyObject,
                                             matching: (Control) -> Bool = { _ in true }) -> Control? {
        var candidates = [root]
        var visited: Set<ObjectIdentifier> = []
        while let item = candidates.popLast() {
            guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
            if let control = item as? Control, matching(control) { return control }
            candidates += AUditControlChildren(item).map { $0 as AnyObject }
        }
        return nil
    }
}
