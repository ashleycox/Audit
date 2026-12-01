import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SpeedMeasurementInterfaceTests {
    private nonisolated static let device = InputChoice(id: .device("demo-interface"), name: "Demo Interface", channels: 4)
    private let locale = Locale(identifier: "en_GB")

    @Test func captureBindingUsesTheVisibleControlAndHonoursBusyAndMissingInputs() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = makeModel()
        let window = makeWindow(model)
        defer { model.close(); window.close() }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        let chord = ShortcutChord("f16", [.option, .command])
        let target = ShortcutTarget(kind: "control", context: SpeedMeasurementShortcuts.scope,
                                    name: "speedMeasurement.capture", action: "Activate")
        // Confirm the capture ID is in the catalogue before routing a local event into the hosted window. The
        // same exposed action should respect availability as inputs and capture state change.
        #expect(SpeedMeasurementShortcuts.targets.contains(target))
        try store.assign(chord, to: target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
            charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: 106))
        #expect(!model.canStart(timed: true, locale: locale))
        _ = router.handle(event, store: store, keyWindow: window)
        #expect(model.operation == nil)

        await loadInputs(model)
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        try #require(router.controls(in: window).contains { $0.target == target })
        try #require(router.handle(event, store: store, keyWindow: window))
        let operation = try #require(model.operation)
        #expect(model.isBusy)
        _ = router.handle(event, store: store, keyWindow: window)
        #expect(model.phase == .starting)
        await operation.value
        #expect(model.canExport)
        #expect(model.report?.source == "Device Demo Interface, channel 1")
        #expect(!window.isVisible)
    }

    @Test func inheritsTheSelectedTrackChannelWithoutArmingTheTrack() async throws {
        let document = TimelineDocument()
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        defer { document.close() }
        let track = TimelineTrack(name: "Turntable", input: .init(source: Self.device.id, firstChannel: 1, channels: 3))
        var project = TimelineProject()
        project.tracks = [track, TimelineTrack(name: "No input")]
        let session = try #require(document.session)
        session.load(project)
        let model = makeModel(document: document)
        await loadInputs(model)
        model.source = .track
        model.trackChannel = 2
        let input = try #require(model.input)
        #expect(input.route == track.input)
        #expect(input.offset == 2)
        #expect(input.label == "Track Turntable, Demo Interface, channel 4")
        #expect(!session.project.tracks[0].armed)
        project.tracks[0].input?.channels = 1
        session.load(project)
        model.trackRouteDidChange()
        #expect(model.trackChannel == 0)
        #expect(model.input?.route.channels == 1)
        model.track = project.tracks[1].id
        #expect(!model.canStart(timed: true, locale: locale))
        #expect(model.inputNote?.contains("Track Settings") == true)
    }

    @Test func capturesFMAndWritesBothReportFormats() async throws {
        let model = makeModel()
        await loadInputs(model)
        model.nominalRPM = "33.3333"
        model.start(timed: true, locale: locale)
        await model.operation?.value
        let report = try #require(model.report)
        #expect(abs(report.result.frequency - 3_156.3) < 0.1)
        #expect(abs((report.rpm ?? 0) - 33.4) < 0.01)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = folder.appending(path: "report.html")
        let csv = folder.appending(path: "report.csv")
        try await report.write(to: html, format: .html)
        try await report.write(to: csv, format: .csv)
        #expect(try String(contentsOf: html, encoding: .utf8).contains("<caption>Frequency and deviation over time</caption>"))
        let rows = try String(contentsOf: csv, encoding: .utf8).split(whereSeparator: \.isNewline)
        #expect(rows.filter { $0.hasPrefix("Reading,") }.count == report.result.readings.count)
        #expect(rows.first(where: { $0.hasPrefix("Summary,Input,") }) == "Summary,Input,\"Device Demo Interface, channel 1\",,,,")
    }

    @Test func frequencyIsAccessibleTextBeforeDuringAndAfterLiveReading() async throws {
        var spoken: [String] = []
        let speech = EditorSpeech(voiceOverEnabled: { true }, post: { message, _ in spoken.append(message) })
        let ready = AsyncStream<Void>.makeStream()
        let stop = AsyncStream<Void>.makeStream()
        defer { ready.continuation.finish(); stop.continuation.finish() }
        let model = SpeedMeasurementModel(speech: speech, loadInputs: { ([Self.device], Self.device.id) },
                                          capture: { _, _, duration, progress in
            guard duration == nil else { return nil }
            let sample = Self.demoTone(duration: 0.5)
            await progress(.init(elapsed: 0.5, sampleRate: sample.sampleRate, preview: sample))
            ready.continuation.yield(())
            for await _ in stop.stream {}
            try Task.checkCancellation()
            return nil
        })
        let window = makeWindow(model)
        defer { model.close(); window.close() }
        await loadInputs(model)
        try expectFrequencyText("Frequency, no reading", in: window)
        model.duration = "invalid"
        model.start(timed: false, locale: locale)
        let operation = try #require(model.operation)
        var iterator = ready.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(model.phase == .monitoring)
        let frequency = try #require(model.displayReading?.frequency)
        #expect(abs(frequency - 3_156.3) < 2)
        let value = frequency.formatted(.number.precision(.fractionLength(2)).locale(locale))
        try expectFrequencyText("Live frequency, \(value) hertz", in: window)
        model.stop()
        await operation.value
        #expect(model.phase == .idle)
        #expect(model.liveReading != nil && model.report == nil)
        try expectFrequencyText("Last live frequency, \(value) hertz", in: window)
        #expect(spoken.isEmpty)
    }

    @Test func numberFieldsRejectPartialNumbersAndUseTheCurrentDecimalSeparator() {
        let model = makeModel()
        model.nominalRPM = "33 1/3"
        #expect(model.settingsIssue(timed: false, locale: locale) != nil)
        model.nominalRPM = ""
        model.reference = .custom
        model.customReference = "3150Hz"
        #expect(model.referenceFrequency(locale: locale) == nil)
        model.customReference = " 3150,5 "
        #expect(model.referenceFrequency(locale: .init(identifier: "de_DE")) == 3150.5)
    }

    @Test func cancellingASecondCapturePreservesTheCompletedReport() async throws {
        let ready = AsyncStream<Void>.makeStream()
        let stop = AsyncStream<Void>.makeStream()
        defer { ready.continuation.finish(); stop.continuation.finish() }
        let model = SpeedMeasurementModel(speech: EditorSpeech(voiceOverEnabled: { false }),
                                          loadInputs: { ([Self.device], Self.device.id) },
                                          capture: { _, _, seconds, progress in
            if seconds == 1 { return Self.demoTone(duration: 1) }
            await progress(.init(elapsed: 0.5, sampleRate: 48_000, preview: nil))
            ready.continuation.yield(())
            for await _ in stop.stream {}
            try Task.checkCancellation()
            return nil
        })
        defer { model.close() }
        await loadInputs(model)
        model.duration = "1"
        model.start(timed: true, locale: locale)
        await model.operation?.value
        let report = try #require(model.report)

        model.duration = "2"
        model.channel = 1
        model.start(timed: true, locale: locale)
        let capture = try #require(model.operation)
        var iterator = ready.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(model.phase == .capturing && !model.canExport)
        model.stop()
        await capture.value
        #expect(model.status == "Capture cancelled.")
        #expect(model.canExport && model.report?.source == report.source)
    }

    @Test func offscreenWindowRendersTheMeterAndSettings() async throws {
        // Hold capture open after signaling readiness. The meter can render its active state while the
        // fixture controls exactly when the simulated input finishes.
        let ready = AsyncStream<Void>.makeStream()
        let proceed = AsyncStream<Void>.makeStream()
        defer { ready.continuation.finish(); proceed.continuation.finish() }
        let model = makeModel {
            ready.continuation.yield(())
            for await _ in proceed.stream {}
        }
        let window = makeWindow(model)
        defer { model.close(); window.close() }
        await loadInputs(model)
        model.detector = .quasiPeak
        model.nominalRPM = "33.3333"
        model.start(timed: true, locale: locale)
        let operation = try #require(model.operation)
        var readyIterator = ready.stream.makeAsyncIterator()
        _ = await readyIterator.next()
        window.setContentSize(.init(width: 560, height: 540))
        await Task.yield()
        try captureQualityWindow(window, name: "speed-wow-flutter-minimum-capturing", appearance: .darkAqua)
        proceed.continuation.finish()
        await operation.value
        try #require(model.report != nil)
        window.setContentSize(.init(width: 660, height: 710))
        await Task.yield()
        try captureQualityWindow(window, name: "speed-wow-flutter", appearance: .aqua)
        window.setContentSize(.init(width: 560, height: 540))
        model.reference = .custom
        model.customReference = "3150"
        await Task.yield()
        try captureQualityWindow(window, name: "speed-wow-flutter-minimum-dark", appearance: .darkAqua, includesTitlebar: true)
        window.setContentSize(.init(width: 1000, height: 780))
        try captureQualityWindow(window, name: "speed-wow-flutter-wide-dark", appearance: .darkAqua, includesTitlebar: true)
        let actual = Set(InterfaceShortcuts().controls(in: window).map(\.target))
        #expect(!actual.contains(SpeedMeasurementShortcuts.retiredReadTarget))
        for (id, verb) in [("customReference", "Focus"), ("rpm", "Focus"), ("duration", "Focus"),
                           ("device", "Activate"), ("channel", "Activate"), ("reference", "Activate"),
                           ("detector", "Activate"), ("weighting", "Activate"), ("refresh", "Activate"),
                           ("monitor", "Activate"), ("capture", "Activate"), ("stop", "Activate"),
                           ("format", "Activate"), ("export", "Activate")] {
            let target = ShortcutTarget(kind: "control", context: SpeedMeasurementShortcuts.scope,
                                        name: "speedMeasurement." + id, action: verb)
            #expect(actual.contains(target), "No shortcut action for \(id)")
        }
        #expect(!window.isVisible)
    }

    @Test func shortcutPresetsReleaseTheRetiredReadFrequencyBinding() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let retired = SpeedMeasurementShortcuts.retiredReadTarget
        let chord = ShortcutChord("f16", [.option, .command])
        let other = ShortcutTarget(.exportSound)
        let otherChord = ShortcutChord("f17", [.option, .command])
        let preset = ShortcutPreset(name: "Custom", bindings: [retired.id: [chord], other.id: [otherChord]])
        let updated = preset.updatingLegacyBindings(.init(defaults: defaults))
        #expect(updated.bindings[retired.id] == nil)
        #expect(updated.bindings[other.id] == [otherChord])
        #expect(!SpeedMeasurementShortcuts.targets.contains(retired))
    }

    private func expectFrequencyText(_ expected: String, in window: NSWindow) throws {
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        var pending = [window as AnyObject, content]
        var visited = Set<ObjectIdentifier>()
        var frequency: AnyObject?
        while let element = pending.popLast(), frequency == nil {
            guard visited.insert(ObjectIdentifier(element)).inserted else { continue }
            if AUditControlString(element, "AXIdentifier") == "speedMeasurement.frequency" {
                frequency = element
            } else {
                pending.append(contentsOf: AUditControlChildren(element).map { $0 as AnyObject })
            }
        }
        let element = try #require(frequency)
        #expect(AUditControlString(element, "AXRole") == "AXStaticText")
        let object = try #require(element as? NSObject)
        let value = #selector(NSAccessibilityProtocol.accessibilityValue)
        try #require(object.responds(to: value))
        #expect(object.perform(value)?.takeUnretainedValue() as? String == expected)
    }

    private func makeModel(document: NSDocument? = nil,
                           afterProgress: @escaping @Sendable () async -> Void = {}) -> SpeedMeasurementModel {
        SpeedMeasurementModel(document: document, speech: EditorSpeech(voiceOverEnabled: { false }),
                              loadInputs: { ([Self.device], Self.device.id) },
                              capture: { _, _, duration, progress in
            guard let duration else { return nil }
            let sample = Self.demoTone(duration: duration)
            let preview = SpeedCapturedSamples(samples: Array(sample.samples.prefix(24_000)), sampleRate: sample.sampleRate)
            await progress(.init(elapsed: duration, sampleRate: sample.sampleRate, preview: preview))
            await afterProgress()
            return sample
        })
    }

    private nonisolated static func demoTone(duration: Double) -> SpeedCapturedSamples {
        let rate = 48_000.0
        let samples = (0..<Int(duration * rate)).map { frame in
            let time = Double(frame) / rate
            let phase = 2 * Double.pi * 3_156.3 * time + 0.4 * sin(2 * Double.pi * 4 * time)
            return Float(0.6 * sin(phase))
        }
        return .init(samples: samples, sampleRate: rate)
    }

    private func loadInputs(_ model: SpeedMeasurementModel) async {
        model.refreshInputs()
        await model.inputLoad?.value
    }

    private func makeWindow(_ model: SpeedMeasurementModel) -> NSWindow {
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpeedMeasurementView(model: model).environment(\.locale, locale)))
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.title = SpeedMeasurementShortcuts.scope
        window.identifier = .init("AUdit.Surface." + SpeedMeasurementShortcuts.scope)
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 660, height: 710))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }
}
