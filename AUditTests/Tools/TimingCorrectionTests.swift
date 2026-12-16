import AppKit
import Testing
@testable import AUdit

struct TimingCorrectionTests {
    @Test func fractionalDelayAndPolarity() throws {
        func pulse(_ x: Double) -> Double { exp(-x * x / 8) }
        let original = (0..<80).map { pulse(Double($0) - 35) }
        let delayed = (0..<150).map { -pulse(Double($0) - 45.25) }
        let result = try RecordingMatch.correlate(original, delayed)
        #expect(abs(result.lag - 10.25) < 0.03)
        #expect(result.inverted)
        #expect(result.score > 0.6)
    }

    @Test func silenceIsUncertain() throws {
        let silence = [Double](repeating: 0, count: 300)
        #expect(try RecordingMatch.correlate(silence, silence).score == 0)
    }

    @Test func linkedChannelsAndMarkersFollowManualRamp() async throws {
        let a = (0..<4096).map { Float(sin(Double($0) / 16)) }
        var clip = try AudioClip(samples: [a, a.map { -$0 }], sampleRate: 48000)
        clip.cueFrames = [2048]
        let map = try SpeedPoint.curve([.init(frame: 0, percent: 100), .init(frame: 4096, percent: 120)], frames: 4096)
        let out = try await map.render(clip)
        #expect(out.frameCount == 4506)
        #expect(out.cueFrames == [2150])
        let samples = out.interleaved(0..<out.frameCount)
        #expect(stride(from: 0, to: samples.count, by: 2).allSatisfy { samples[$0] == -samples[$0 + 1] })
    }

    @Test func transferToneReturnsToReference() async throws {
        let samples = (0..<48000).map { Float(0.6 * sin(2 * .pi * 1020 * Double($0) / 48000)) }
        let audio = try AudioClip(samples: [samples], sampleRate: 48000)
        let curve = try await SpeedPoint.measure(audio, channel: 0, reference: 1000)
        let corrected = try await SpeedPoint.curve(curve, frames: audio.frameCount).render(audio)
        let before = try #require(curve.first)
        let after = try await SpeedPoint.measure(corrected, channel: 0, reference: 1000)
        #expect(abs(before.percent - 102) < 0.1)
        #expect(abs(after.map(\.percent).reduce(0, +) / Double(after.count) - 100) < 0.02)
    }
}

extension TimingCorrectionTests {
    @MainActor @Test func reviewWindows() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let model = TimingEditor(command: .alignRecording, source: audio, defaults: defaults)
        let ref = TimingEditor.Reference(id: UUID(), title: "audit-demo.wav", audio: audio, start: 0)
        model.references = [ref]
        model.referenceID = ref.id
        model.anchors = [.init(source: 120.25, target: 100, confidence: 0.96),
                         .init(source: 24022, target: 24000, confidence: 0.24, enabled: false),
                         .init(source: 47024, target: 47000, confidence: 0.98)]
        try inspectEditSheet(TimingEditorView(model: model) {}, "alignment", 928, 680)
        let speed = TimingEditor(command: .restoreSpeed, source: audio, defaults: defaults)
        speed.speeds = [.init(frame: 0, percent: 101), .init(frame: 48000, percent: 99)]
        try inspectEditSheet(TimingEditorView(model: speed) {}, "restore-speed", 928, 680)
    }

    @Test func driftAcrossThreeMatches() async throws {
        let data = (0..<24000).map { Float(sin(Double($0 * $0) * 0.123)) }
        var late = [Float](repeating: 0, count: 24050)
        for i in data.indices { late[i + 10 + (i / 8000)] = -data[i] }
        let reference = try AudioClip(samples: [data], sampleRate: 8000)
        let delayed = try AudioClip(samples: [late], sampleRate: 8000)
        let anchors = try await RecordingMatch.measure(delayed, against: reference, channel: 0, referenceChannel: 0, search: 0.02, interval: 1.5)
        #expect(anchors.count == 3)
        #expect(anchors.allSatisfy { $0.enabled && $0.inverted })
        let map = try TimingMap(anchors)
        #expect(abs(map.target(330) - 320) < 0.05)
        #expect(abs(map.target(23692) - 23680) < 0.05)
    }
}

extension TimingCorrectionTests {
    @MainActor @Test func navigateAndEditAcrossSpeedPages() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let model = TimingEditor(command: .restoreSpeed, source: audio, defaults: defaults)
        model.speeds = (0...400).map { SpeedPoint(frame: $0 * 100, percent: 101) }
        model.position = 39978
        model.findFrame()
        #expect(model.page == 2)
        #expect(model.position == 40000)
        #expect(model.visibleSpeeds.count == 1)
        model.removeSelected()
        #expect(model.page == 1)
        model.showPage(0)
        #expect(model.position == 0)
        model.position = 45000
        model.value = 98
        model.setPoint(update: true)
        #expect(model.speeds.count == 400)
        #expect(model.visibleSpeeds.last?.percent == 98)
        #expect(model.page == 1)
        model.showPage(1)
        try inspectEditSheet(TimingEditorView(model: model) {}, "restore-pages", 928, 680)
    }

    @Test func longCurveExtrapolatesAtConstantSpeedOutsideMeasuredPoints() throws {
        let points = (1...20001).map { SpeedPoint(frame: $0 * 48, percent: 125) }
        let end = 20002 * 48
        let map = try SpeedPoint.curve(points, frames: end)
        for index in [end, 0, 49012, 13, 98012, end - 8, 48] {
            #expect(abs(map.target(index) - Double(index) * 1.25) < 0.0001)
        }
    }
}

extension TimingCorrectionTests {
    @Test func localCompressionLeavesOtherPassagesBitExact() async throws {
        // A tone above half the input Nyquist must be removed only in
        // the portion played at double speed, where it would alias.
        let samples = (0..<8192).map { Float(sin(2 * .pi * 0.38 * Double($0))) }
        let audio = try AudioClip(samples: [samples], sampleRate: 48000)
        let map = try TimingMap([.init(source: 0, target: 0), .init(source: 4096, target: 4096),
                                 .init(source: 8192, target: 6144)])
        let output = try await map.render(audio)
        #expect(output.interleaved(0..<4096) == audio.interleaved(0..<4096))
        #expect(output.interleaved(4200..<6100).allSatisfy { abs($0) < 0.0002 })
    }
}

extension TimingCorrectionTests {
    @MainActor @Test(arguments: [EditorCommand.alignRecording, .restoreSpeed])
    func pointCollisionAndUndoKeepBothOriginalPoints(_ command: EditorCommand) throws {
        let audio = try AudioClip.silence(frames: 2048, sampleRate: 48_000, channels: 1)
        let model = TimingEditor(command: command, source: audio, defaults: .standard)
        for frame in [100.0, 200.0, 300.0] {
            model.position = frame
            model.value = model.alignment ? frame : 100
            model.setPoint(update: false)
        }
        let original = model.selected
        model.position = 200
        model.setPoint(update: true)
        #expect(!model.issue.isEmpty)
        #expect(model.selected == original)
        #expect(model.anchors.count + model.speeds.count == 3)
        if model.alignment {
            model.position = 300
            model.value = 190
            model.setPoint(update: true)
            #expect(model.issue.contains("200"))
            #expect(model.anchors.last?.target == 300)
        }
        model.clear()
        #expect(!model.hasRows)
        model.undo()
        #expect(model.selected == original && model.position == 300)
        model.undo(redo: true)
        #expect(!model.hasRows)
        model.undo()
        model.removeSelected()
        #expect(model.anchors.count + model.speeds.count == 2)
        model.undo()
        #expect(model.selected == original)
    }

    @MainActor @Test func mergePreservesHandCorrectionsAndExclusions() throws {
        let audio = try AudioClip.silence(frames: 1000, sampleRate: 48_000, channels: 1)
        let model = TimingEditor(command: .alignRecording, source: audio, defaults: .standard)
        let points = [TimingAnchor(source: 100, target: 100), TimingAnchor(source: 200, target: 200)]
        model.replaceMeasurements(points, merging: false)
        model.enable(points[0].id, false)
        model.selected = points[1].id
        model.position = 200
        model.value = 215
        model.setPoint(update: true)
        let next = points + [TimingAnchor(source: 300, target: 300)]
        model.replaceMeasurements(next, merging: true)
        #expect(model.anchors.count == 3)
        #expect(!model.anchors[0].enabled && model.anchors[1].target == 215)
        model.filterBy(.manual)
        #expect(model.visibleAnchors.count == 2)
        model.undo()
        #expect(model.anchors.count == 2)
        model.replaceMeasurements(next, merging: false)
        #expect(model.anchors == next && model.manual.isEmpty)
        model.undo()
        #expect(model.manual.count == 2)
        model.selected = points[0].id
        model.removeSelected()
        model.replaceMeasurements(next, merging: true)
        #expect(!model.anchors.contains { $0.source == 100 })
        model.undo()
        model.undo()
        #expect(model.anchors.count == 2)
    }

    @Test func alignmentReviewUsesTheRenderersFrameBoundaries() async throws {
        let audio = try AudioClip.silence(frames: 900, sampleRate: 48_000, channels: 1)
        let map = try TimingMap([.init(source: 12, target: 0), .init(source: 212, target: 100)])
        for policy in TimingBoundary.Policy.allCases {
            let review = try TimingBoundary(map: map, frames: 900, rate: 48_000, location: 123, reference: nil, clip: false, policy: policy)
            #expect(review.allowed == (policy != .undecided))
            #expect(review.atRisk == 12 && review.original == 123..<1023)
            #expect(review.discarded == (policy == .preserve ? 0 : 12))
            #expect(review.result == 123..<(policy == .preserve ? 573 : 567))
            let output = try await map.render(audio, origin: review.origin)
            #expect(output.frameCount == review.result.count)
        }
        let earlier = try TimingBoundary(map: map, frames: 900, rate: 48_000, location: 700, reference: 200, clip: true, policy: .undecided)
        #expect(earlier.result == 194..<644 && earlier.atRisk == 0 && earlier.allowed)
        let later = try TimingMap([.init(source: 0, target: 16)])
        let delayed = try TimingBoundary(map: later, frames: 900, rate: 48_000, location: 0, reference: nil, clip: false, policy: .undecided)
        #expect(delayed.result == 0..<916 && delayed.atRisk == 0 && delayed.allowed)
        #expect(try await later.render(audio, origin: delayed.origin).frameCount == delayed.result.count)
    }

    @MainActor @Test func suspectsAndManualSpeedPointsRemainReachableAcrossPages() throws {
        let audio = try AudioClip.silence(frames: 48000, sampleRate: 48_000, channels: 1)
        let model = TimingEditor(command: .restoreSpeed, source: audio, defaults: .standard)
        model.speeds = (0...400).map { SpeedPoint(frame: $0 * 100, percent: $0 == 200 ? 104 : 100) }
        model.showPage(0)
        model.nextSuspect()
        #expect(model.page == 1 && model.position == 20000)
        model.nextSuspect()
        #expect(model.position == 20100)
        model.nextSuspect(backwards: true)
        #expect(model.position == 20000)
        model.value = 100
        model.setPoint(update: true)
        model.filterBy(.manual)
        #expect(model.displayedSpeeds.count == 1 && model.value == 100)
        model.removeSelected()
        #expect(model.speeds.count == 400 && model.displayedSpeeds.isEmpty)
        model.undo()
        #expect(model.displayedSpeeds.count == 1)
    }

    @MainActor @Test func timingDefaultsAreCheckedAgainstTheSource() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(4, forKey: "timing.channel")
        defaults.set(12000.0, forKey: "timing.frequency")
        defaults.set(0.8, forKey: "timing.confidence")
        let audio = try AudioClip.silence(frames: 8000, sampleRate: 8_000, channels: 2)
        let model = TimingEditor(command: .restoreSpeed, source: audio, defaults: defaults)
        #expect(model.channel == 1 && model.frequency == 3600 && model.confidence == 0.8 && !model.issue.isEmpty)
        defaults.removePersistentDomain(forName: suite)
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(.init(width: 830, height: 610))
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.key == "timing.confidence" })
        controller.navigation.show(.analysis, setting: entry)
        await controller.navigation.revealTask?.value
        try captureQualityWindow(window, name: "settings-timing", appearance: .aqua)
    }
}

extension TimingCorrectionTests {
    /// Both tables page through the same controls. The first Down Arrow must
    /// move to the second measurement even after opening on a later page.
    @MainActor @Test(arguments: [EditorCommand.alignRecording, .restoreSpeed])
    func keyboardSelectionOnAFullPage(_ command: EditorCommand) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        let model = TimingEditor(command: command, source: audio, defaults: defaults)
        let ids: [UUID]
        if model.alignment {
            model.anchors = (0..<400).map { index in
                let frame = Double(index * 100)
                return TimingAnchor(source: frame, target: frame, confidence: 1)
            }
            ids = model.anchors.map(\.id)
        } else {
            model.speeds = (0..<400).map { SpeedPoint(frame: $0 * 100, percent: 101) }
            ids = model.speeds.map(\.id)
        }
        model.showPage(1)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimingEditorView(model: model) {}, sizing: []))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 928, height: 680))
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap(table(in:)).first
        }
        let rows = try #require(table(in: root))
        #expect(rows.numberOfRows == 200)
        #expect(rows.selectedRow == 0)
        try #require(window.makeFirstResponder(rows))
        let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
            timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "\u{F701}",
            charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125))
        rows.keyDown(with: down)
        root.layoutSubtreeIfNeeded()
        #expect(rows.selectedRow == 1)
        #expect(model.selected == ids[201])
    }
}
