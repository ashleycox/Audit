import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct AnalysisRestorationTests {
    private let defaults: UserDefaults
    private let speech: EditorSpeech
    private let clipped = 102..<105

    init() throws {
        defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }

    @Test(arguments: [1.0, -1.0])
    func reconstructionRestoresACrestWithoutChangingTheOtherChannel(sign: Double) async throws {
        let source = try fixture(sign: sign)
        let replacement = try ClippingReconstruction.replacement(in: source, channel: 0, range: clipped, extent: 0..<source.frameCount)
        // Replace only the clipped plateau in the selected channel. Comparing the opposite channel and both
        // surrounding ranges protects the unaffected samples in either clipping polarity.
        let repaired = try source.replacing(clipped, with: replacement)
        #expect(repaired.frameCount == source.frameCount)
        #expect(repaired.samples(channel: 1, in: 0..<source.frameCount) == source.samples(channel: 1, in: 0..<source.frameCount))
        #expect(repaired.interleaved(0..<clipped.lowerBound) == source.interleaved(0..<clipped.lowerBound))
        #expect(repaired.interleaved(clipped.upperBound..<source.frameCount) == source.interleaved(clipped.upperBound..<source.frameCount))
        #expect(Double(repaired.samples(channel: 0, in: 103..<104)[0]) * sign > 1.2)
    }

    @Test func aVaryingOverloadIsNotTreatedAsAClippedPlateau() throws {
        let source = try AudioClip(samples: [[0.2, 0.8, 1.1, 1.2, 1.1, 0.8, 0.2]], sampleRate: 8_000)
        #expect(throws: ToolFailure.self) {
            try ClippingReconstruction.replacement(in: source, channel: 0, range: 2..<5, extent: 0..<7)
        }
    }

    @Test func waveformFindingPreviewsAndAppliesOneUndoableRepair() async throws {
        let source = try fixture()
        let document = SoundDocument()
        defer { document.close() }
        let editor = EditorSession(clip: source, displayName: "Clipped speech", speech: speech, defaults: defaults)
        document.waveform = editor
        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo
        let player = SilentPlayback()
        let model = AnalysisWorkspace(document: document, defaults: defaults, transport: player)
        model.run(.quality)
        await model.waitForOperation()
        let finding = try #require(model.results.rows.first { $0.kind == .overload })
        try #require(model.canRepairClipping(finding))

        model.prepareClippingRepair(finding)
        await model.waitForOperation()
        let repair = try #require(model.clippingRepair)
        model.auditionClippingRepair(repair, original: false)
        #expect(player.isRunning && player.clip.sampleIdentity == repair.repaired.sampleIdentity)
        #expect(editor.clip.sampleIdentity == source.sampleIdentity)
        editor.seek(to: 39)
        editor.select(25..<300)
        undo.beginUndoGrouping()
        editor.setCues([103])
        undo.endUndoGrouping()
        undo.removeAllActions()
        undo.beginUndoGrouping()
        model.applyClippingRepair(repair)
        undo.endUndoGrouping()

        #expect(!player.isRunning && model.clippingRepair == nil)
        #expect(editor.clip.samples(channel: 0, in: clipped).max() ?? 0 > 1.2)
        #expect(editor.position == 39 && editor.selection == 25..<300 && editor.cues == [103])
        #expect(undo.undoActionName == "Repair Clipping")
        undo.undo()
        #expect(editor.clip.sampleIdentity == source.sampleIdentity && editor.cues == [103])
    }

    @Test func projectFindingRepairsOnlyItsClipOccurrence() async throws {
        let source = try fixture()
        let asset = UUID()
        let length = source.frameCount
        let first = TimelineRegion(asset: asset, name: "First take", start: 0, source: 0..<length)
        let second = TimelineRegion(asset: asset, name: "Second take", start: length, source: 0..<length)
        let track = TimelineTrack(name: "Voice", regions: [first, second])
        let session = TimelineSession(speech: speech, defaults: defaults)
        session.load(.init(sampleRate: source.sampleRate, tracks: [track], assets: [asset: source]))
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        let model = AnalysisWorkspace(document: document, defaults: defaults)
        model.run(.quality)
        await model.waitForOperation()
        let mixFinding = try #require(model.results.rows.first { $0.kind == .overload })
        #expect(!model.canRepairClipping(mixFinding))

        model.track = track.id
        model.synchronize()
        model.run(.quality)
        await model.waitForOperation()
        let finding = try #require(model.results.rows.first { $0.kind == .overload && $0.range == clipped })
        model.prepareClippingRepair(finding)
        await model.waitForOperation()
        model.applyClippingRepair(try #require(model.clippingRepair))

        let clips = try #require(session.project.tracks.first).regions
        #expect(clips[0].id == first.id && clips[0].source == first.source && clips[0].asset != asset)
        #expect(clips[1] == second)
        #expect(session.project.assets[asset]?.sampleIdentity == source.sampleIdentity)
        #expect(session.project.assets[clips[0].asset]?.samples(channel: 0, in: clipped).max() ?? 0 > 1.2)
    }

    @Test func truePeakSeesAnInterSampleCrest() async throws {
        // Phase-shifted Fs/4 sine from the EBU Tech 3341 test signals.
        let source = try AudioClip(samples: [(0..<48_000).map { frame in
            Float(0.5 * sin(Double(frame) * .pi / 2 + .pi / 4))
        }], sampleRate: 48_000)
        let peak = try #require(try TruePeakAnalysis.measure(source, range: 100..<47_900).first)
        // The phase offset puts the crest between sample centers. A reported amplitude near 0.5 requires
        // interpolation, since the stored sample magnitudes sit lower.
        let level = try #require(peak.decibels)
        #expect(abs(level - -6.02) < 0.4)
        #expect(peak.amplitude > 0.45 && (100..<47_900).contains(peak.frame))
    }

    @Test func channelPeakPositionsUseSampleFramesRatherThanInterleavedOffsets() throws {
        var left = [Float](repeating: 0, count: 9_000), right = left
        left[8_181] = 0.625
        right[8_217] = -0.75
        let source = try AudioClip(samples: [left, right], sampleRate: 48_000)
        let peaks = try TruePeakAnalysis.measure(source, range: 0..<source.frameCount)
        #expect(peaks.map(\.amplitude) == [0.625, 0.75])
        #expect(peaks.map(\.frame) == [8_181, 8_217])
    }

    @Test func shortTermReportUsesCompleteThreeSecondWindowsAndExportsPositions() async throws {
        let rate = 8_000
        let source = try AudioClip(samples: [(0..<(6 * rate)).map { frame in
            let amplitude = frame < 3 * rate ? 0.05 : 0.2
            return Float(amplitude * sin(Double(frame) * 2 * .pi * 997 / Double(rate)))
        }], sampleRate: Double(rate))
        let report = try await LoudnessReport.measure(source, range: rate..<(6 * rate))
        #expect(report.windows.map(\.range) == [8_000..<32_000, 16_000..<40_000, 24_000..<48_000])
        #expect(report.loudestFirst.first?.range == 24_000..<48_000)
        #expect(report.integrated != nil)

        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try await report.writeCSV(to: url, channel: 1)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("Integrated loudness,2,8000,48000"))
        #expect(text.contains("Short-term loudness,2,24000,48000,3.000000,6.000000"))
    }

    @Test func repairAndLoudnessViewsRenderOffscreen() async throws {
        let document = SoundDocument()
        defer { document.close() }
        let editor = EditorSession(clip: try fixture(), displayName: "Repair and loudness", speech: speech, defaults: defaults)
        document.waveform = editor
        let player = SilentPlayback()
        let model = AnalysisWorkspace(document: document, defaults: defaults, transport: player)
        model.run(.quality)
        await model.waitForOperation()
        let finding = try #require(model.results.rows.first { $0.kind == .overload })
        model.prepareClippingRepair(finding)
        await model.waitForOperation()
        let repair = try #require(model.clippingRepair)
        try await capture(AnalysisClippingRepairView(model: model, repair: repair), name: "repair-clipping",
                          scope: AnalysisClippingRepairView.scope, min: .init(width: 430, height: 240)) { window in
            let target = ShortcutTarget(kind: "control", context: AnalysisClippingRepairView.scope, name: "clippingRepair.original", action: "Activate")
            let action = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
            #expect(action.perform())
            #expect(player.clip.sampleIdentity == repair.original.sampleIdentity && player.isRunning)
            model.stopPreview()
        }
        model.dismissClippingRepair()

        let source = try AudioClip(samples: [(0..<48_000).map { Float(0.2 * sin(Double($0) * .pi / 4)) }], sampleRate: 8_000)
        editor.change(to: source, playhead: 0, selected: 0..<48_000, name: "Fixture")
        model.run(.loudness)
        await model.waitForOperation()
        #expect(model.measurement == .loudness && model.tab == .measurements && model.loudnessReport?.windows.count == 4)
        try await capture(AnalysisBrowser(model: model), name: "loudness-report", scope: "Audio Analysis", min: .init(width: 580, height: 460)) { window in
            let actions = InterfaceShortcuts().controls(in: window)
            let target = ShortcutTarget(kind: "control", context: "Audio Analysis", name: "analysis.loudnessMove", action: "Activate")
            let move = try #require(actions.first { $0.target == target })
            #expect(!move.perform())
        }
    }

    private func capture(_ view: some View, name: String, scope: String, min: NSSize, verify: (NSWindow) throws -> Void) async throws {
        let root = view.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(root))
        window.identifier = NSUserInterfaceItemIdentifier("AUdit.Surface." + scope)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (size, appearance) in [(min, NSAppearance.Name.aqua), (.init(width: 880, height: 620), .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
            if size == min { try verify(window) }
            try captureQualityWindow(window, name: "\(name)-\(Int(size.width))", appearance: appearance)
        }
        #expect(!window.isVisible)
    }

    private func fixture(sign: Double = 1) throws -> AudioClip {
        var left = [Float](repeating: 0.1, count: 8_000)
        left.replaceSubrange(100..<107, with: [0.35, 0.82, 1, 1, 1, 0.82, 0.35].map { Float($0 * sign) })
        return try AudioClip(samples: [left, [Float](repeating: -0.18, count: left.count)], sampleRate: 8_000)
    }
}
