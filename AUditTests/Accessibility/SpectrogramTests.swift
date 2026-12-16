import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SpectrogramTests {
    @Test func measuresSampleCentredFrequencyAndLevel() async throws {
        let rate = 8_000.0
        let samples = (0..<4_000).map { Float(0.5 * sin(2 * .pi * 125 * Double($0) / rate)) }
        let clip = try AudioClip(samples: [samples], sampleRate: rate)

        // Ask for 124 Hz beside a known 125 Hz tone. This checks that the measurement finds a nearby peak and
        // converts its amplitude to decibels.
        let result = try await SpectrogramMeasurement.measure(.init(frame: 2_000, frequency: 124), in: clip, channel: 0)

        #expect(result.frequency == 125)
        #expect(abs(result.level - 20 * log10(0.5)) < 0.1)
    }

    @Test func localSpectrumDragSetsExactBracketsAndKeepsPlayhead() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 8_000, sampleRate: 8_000, channels: 1), defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        let input = SpectrogramInput(frame: .zero)
        input.session = session
        window.contentView = input
        session.seek(to: 700)
        session.setVisibleRange(2_000..<6_000)
        session.perform(.toggleSpectrogram)

        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 50), modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        input.mouseDown(with: try event(.leftMouseDown, x: 120))
        input.mouseDragged(with: try event(.leftMouseDragged, x: 260))
        input.mouseUp(with: try event(.leftMouseUp, x: 260))

        #expect(session.selection == 3_200..<4_600)
        #expect(session.spectralSelection == nil)
        #expect(session.position == 700)
        #expect(!window.isVisible)
    }

    @Test func diagonalDragSelectsTimeAndFrequencyTogether() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 8_000, sampleRate: 8_000, channels: 1), defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        let input = SpectrogramInput(frame: .zero)
        input.session = session
        window.contentView = input
        session.seek(to: 700)
        session.setVisibleRange(2_000..<6_000)
        session.perform(.toggleSpectrogram)

        func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        input.mouseDown(with: try event(.leftMouseDown, x: 120, y: 20))
        input.mouseDragged(with: try event(.leftMouseDragged, x: 260, y: 60))
        input.mouseUp(with: try event(.leftMouseUp, x: 260, y: 60))

        let band = try #require(session.spectralSelection)
        let axis = SpectrogramFrequencyAxis(rate: session.clip.sampleRate)
        #expect(band.frames == 3_200..<4_600)
        #expect(abs(band.frequencies.lowerBound - axis.frequency(at: 0.8)) < 0.001)
        #expect(abs(band.frequencies.upperBound - axis.frequency(at: 0.4)) < 0.001)
        #expect(session.selection == band.frames && session.position == 700)
        session.perform(.clearSpectralSelection)
        #expect(session.spectralSelection == nil && session.selection == band.frames)
    }

    @Test func escapingAnEdgeScrolledSpectralDragRestoresTheViewport() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 8_000, sampleRate: 8_000, channels: 1), defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        let input = SpectrogramInput()
        input.session = session
        var draft: SpectrogramDrag?
        input.onDrag = { draft = $0 }
        window.contentView = input
        session.setVisibleRange(2_000..<6_000)
        session.select(3_000..<3_500)
        session.perform(.toggleSpectrogram)

        func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        input.mouseDown(with: try mouse(.leftMouseDown, x: 200, y: 20))
        input.mouseDragged(with: try mouse(.leftMouseDragged, x: 392, y: 60))
        #expect(input.scrollRangeDrag(by: 40))
        #expect(session.visibleRange == 2_400..<6_400 && draft?.spectralSelection?.frames == 4_000..<6_320)

        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        input.keyDown(with: escape)
        input.mouseUp(with: try mouse(.leftMouseUp, x: 392, y: 60))

        #expect(session.visibleRange == 2_000..<6_000 && session.selection == 3_000..<3_500)
        #expect(draft == nil && session.spectralSelection == nil && !window.isVisible)
    }

    @Test func spectrumChannelCanOverrideEditChannelAndReturnToFollowing() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 1_000, sampleRate: 8_000, channels: 2), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: name) }
        session.perform(.toggleSpectrogram)
        session.perform(.editLeftChannel)
        #expect(session.spectrogramChannel == 0)
        session.perform(.chooseSpectrogramChannel)
        #expect(session.navigation.dialog == .spectrogramChannel)
        #expect(session.setSpectrogramChannel(1, for: session.clip.sampleIdentity))
        #expect(session.spectrogramChannel == 1 && session.selectedChannels == [0])
        #expect(session.setSpectrogramChannel(nil, for: session.clip.sampleIdentity))
        #expect(session.spectrogramChannel == 0)
    }

    @Test func dividerDragAndShortcutShareTheConstrainedHeight() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 1_000, sampleRate: 8_000, channels: 1), defaults: defaults)
        let layout = SpectrogramSplitLayout(height: 400, waveformMinimum: 100)
        session.navigation.spectrogramLayout = layout
        session.perform(.toggleSpectrogram)
        let input = SpectrogramDividerInput(frame: .zero)
        input.session = session
        input.height = layout.automatic
        input.setAccessibilityEnabled(true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 50), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = input
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        func event(_ type: NSEvent.EventType, y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 100, y: y), modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        input.mouseDown(with: try event(.leftMouseDown, y: 12))
        input.mouseDragged(with: try event(.leftMouseDragged, y: 42))
        input.mouseUp(with: try event(.leftMouseUp, y: 42))
        #expect(session.navigation.spectrogramHeight == layout.automatic + 30)
        #expect(input.accessibilityPerformDecrement())
        #expect(session.navigation.spectrogramHeight == layout.automatic + 6)
        session.setSpectrogramHeight(10_000)
        #expect(!session.canPerform(.increaseSpectrogramHeight))
        session.perform(.resetSpectrogramHeight)
        #expect(session.navigation.spectrogramHeight == nil)
    }

    @Test func attenuationKeepsTheOtherChannelAndEveryFrameOutsideTheRectangle() async throws {
        let source = try mixedTone()
        let request = testAttenuation(channel: 1)
        let output = try await request.apply(to: source)

        #expect(output.frameCount == source.frameCount && output.cuePoints == source.cuePoints)
        #expect(output.samples(channel: 0, in: 0..<source.frameCount) == source.samples(channel: 0, in: 0..<source.frameCount))
        let bounds = request.selection.frames
        for ranges in [0...bounds.lowerBound, (bounds.upperBound - 1)...(source.frameCount - 1)] {
            let range = ranges.lowerBound..<(ranges.upperBound + 1)
            #expect(output.samples(channel: 1, in: range) == source.samples(channel: 1, in: range))
        }
        let steady = 6_000..<10_000
        let hum = amplitude(output, channel: 1, frames: steady, hz: 62.5)
        let other = amplitude(output, channel: 1, frames: steady, hz: 500)
        #expect(abs(hum - 0.04) < 0.004)
        #expect(abs(other - 0.21) < 0.004)
    }

    @Test func auditionUsesTheSameFilteringAsApplyAndRemovedSignalCompletesTheOriginal() async throws {
        let source = try mixedTone()
        let request = testAttenuation(channel: 1)
        let slice = 5_123..<8_891
        let full = try await request.apply(to: source)
        let original = try await request.audition(.original, in: source, frames: slice)
        let processed = try await request.audition(.processed, in: source, frames: slice)
        let removed = try await request.audition(.removed, in: source, frames: slice)
        let expected = try full.sliced(slice).selectingChannels([1]).interleaved(0..<slice.count)
        let originalValues = original.interleaved(0..<slice.count)
        let previewValues = processed.interleaved(0..<slice.count)
        let removedValues = removed.interleaved(0..<slice.count)
        #expect(zip(expected, previewValues).allSatisfy { abs($0 - $1) < 1e-10 })
        #expect(slice.indices.allSatisfy { frame in
            let index = frame - slice.lowerBound
            return abs(originalValues[index] - (previewValues[index] + removedValues[index])) < 1e-12
        })
    }

    @Test func invalidAudioCannotProduceAnAuditionOrAReplacement() async throws {
        var samples = Array(repeating: Float(0.25), count: 500)
        // Put the invalid sample inside both the spectral edit and the requested audition. Each path must
        // validate the signal before handing data to the Fourier processing stage.
        samples[250] = .infinity
        let clip = try AudioClip(samples: [samples], sampleRate: 8_000)
        let selection = SpectralSelection(frames: 200..<300, frequencies: 40...70)
        let request = SpectralAttenuation(selection: selection, channel: 0, decibels: 18)
        await #expect(throws: AudioEditError.self) { try await request.apply(to: clip) }
        await #expect(throws: AudioEditError.self) { try await request.audition(.original, in: clip, frames: 240..<260) }
    }

    @Test func cancelledAttenuationLeavesTheDocumentAndUndoHistoryUntouched() async throws {
        let (defaults, name) = try preferences()
        let session = editor(try mixedTone(), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: name) }
        let undo = UndoManager()
        session.undoManager = undo
        let request = testAttenuation(channel: 0)
        let original = session.clip.sampleIdentity
        session.perform(.toggleSpectrogram)
        #expect(session.selectSpectrum(request.selection, for: original))
        #expect(session.applySpectralAttenuation(request, for: original))
        session.perform(.cancelProcessing)
        await session.awaitRecordingEdit()
        #expect(session.clip.sampleIdentity == original && !undo.canUndo && !session.processing)
    }

    @Test func applyAndUndoRetainTheOriginalSelectionAndEditChannel() async throws {
        let (defaults, name) = try preferences()
        let session = editor(try mixedTone(), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: name) }
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        let request = testAttenuation(channel: 1)
        let original = session.clip.sampleIdentity
        session.perform(.toggleSpectrogram)
        session.perform(.editLeftChannel)
        #expect(session.setSpectrogramChannel(1, for: original))
        #expect(session.selectSpectrum(request.selection, for: original))
        session.seek(to: 800)
        let view = 400..<10_000
        session.setVisibleRange(view)
        session.perform(.attenuateSpectralSelection)
        #expect(session.navigation.dialog == .spectralAttenuation)

        undo.beginUndoGrouping()
        #expect(session.applySpectralAttenuation(request, for: original))
        await session.awaitRecordingEdit()
        undo.endUndoGrouping()
        #expect(session.clip.sampleIdentity != original && undo.canUndo)
        #expect(session.visibleRange == view && session.position == 800)
        #expect(session.selection == request.selection.frames && session.selectedChannels == [0])
        undo.undo()
        #expect(session.clip.sampleIdentity == original)
        #expect(session.selection == request.selection.frames && session.selectedChannels == [0])
    }

    @Test func inspectorRevealsPointWithoutMovingPlayheadOrBrackets() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 8_000, sampleRate: 8_000, channels: 1), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: name) }
        session.seek(to: 40)
        session.select(50..<100)
        session.setVisibleRange(0..<2_000)

        #expect(!session.canPerform(.inspectSpectrogram))
        session.perform(.toggleSpectrogram)
        session.perform(.inspectSpectrogram)
        #expect(session.navigation.dialog == .spectrogramInspector)
        let point = SpectrogramProbe(frame: 7_700, frequency: 125)
        #expect(session.showSpectrogramPoint(point, for: session.clip.sampleIdentity))
        #expect(session.spectrogramProbe == point)
        #expect(session.visibleRange == 6_000..<8_000)
        #expect(session.position == 40)
        #expect(session.selection == 50..<100)
    }

    @Test func assignedInspectorKeyHonoursTheEnabledState() throws {
        let (defaults, name) = try preferences()
        let session = editor(try .silence(frames: 8_000, sampleRate: 8_000, channels: 1), defaults: defaults)
        let empty = editor(.empty, defaults: defaults)
        defer { empty.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("i"), to: .inspectSpectrogram, replacingConflict: true)
        let input = WaveformInput(frame: .zero)
        input.shortcuts = store
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                               context: nil, characters: "i", charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34))
        input.session = empty
        input.keyDown(with: key)
        #expect(empty.navigation.dialog == nil)

        input.session = session
        session.perform(.toggleSpectrogram)
        session.documentAllowsEdits = { false }
        input.keyDown(with: key)
        #expect(session.navigation.dialog == nil)
        session.documentAllowsEdits = { true }
        input.keyDown(with: key)
        #expect(session.navigation.dialog == .spectrogramInspector)
    }

    @Test func spectrumFitsCompactAndWideWaveformWindows() async throws {
        let (defaults, name) = try preferences()
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        defaults.set(true, forKey: EditorDisplay.Key.strongGuides)
        let rate = 8_000.0
        let samples = (0..<16_000).map { frame -> Float in
            let time = Double(frame) / rate
            let hum = 0.34 * sin(2 * .pi * 62.5 * time)
            let sweep = time >= 0.4 && time < 1.35 ? 0.28 * sin(2 * .pi * (180 * time + 400 * time * time)) : 0
            return frame == 10_000 ? 0.95 : Float(hum + sweep)
        }
        var clip = try AudioClip(samples: [samples, samples.map { $0 * 0.5 }], sampleRate: rate)
        clip.cuePoints = [.init(frame: 3_200, name: "Sweep starts"), .init(frame: 10_000, name: "Click")]
        let session = editor(clip, defaults: defaults)
        session.perform(.toggleSpectrogram)
        let rectangle = SpectralSelection(frames: 4_200..<10_600, frequencies: 45...650)
        session.selectSpectrum(rectangle, for: clip.sampleIdentity)
        session.seek(to: 6_000)
        session.setSpectrogramProbe(.init(frame: 10_000, frequency: 1_000))
        let view = EditorView(session: session).background(Color(nsColor: .windowBackgroundColor)).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }

        for (width, height, appearance, label) in [
            (420, 320, NSAppearance.Name.aqua, "compact-light"),
            (860, 580, .accessibilityHighContrastAqua, "high-contrast"),
            (1440, 900, .darkAqua, "wide-dark")
        ] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(NSSize(width: width, height: height))
            let content = try #require(window.contentView)
            let deadline = ContinuousClock.now + .seconds(4)
            func detailHasSamples() -> Bool {
                guard let input = find(WaveformInput.self, in: content, where: { !$0.overview }),
                      let elements = input.accessibilityChildren() as? [NSAccessibilityElement] else { return false }
                return elements.contains { ($0.accessibilityValue() as? String)?.hasPrefix("First sample above") == true }
            }
            while ContinuousClock.now < deadline {
                content.layoutSubtreeIfNeeded()
                if let input = find(SpectrogramInput.self, in: content),
                   let reading = input.accessibilityValue() as? String,
                   reading.contains("hertz"), !reading.contains("Calculating"), !reading.contains("unavailable"),
                   detailHasSamples() { break }
                await Task.yield()
            }
            let input = try #require(find(SpectrogramInput.self, in: content))
            let waveform = try #require(find(WaveformInput.self, in: content, where: { !$0.overview }))
            let reading = try #require(input.accessibilityValue() as? String)
            #expect(!reading.contains("Calculating") && !reading.contains("unavailable"))
            #expect(reading.contains("Spectral selection"))
            #expect(detailHasSamples())
            #expect(input.bounds.width == waveform.bounds.width)
            #expect(input.visibleRect.height >= 24)
            #expect(waveform.visibleRect.height >= 80)
            #expect(!window.isVisible)
            try captureQualityWindow(window, name: "spectrogram-\(label)", appearance: appearance)
        }
    }

    @Test func spectralEditingSheetsExposeEachNamedKeyboardAction() throws {
        let (defaults, name) = try preferences()
        let session = editor(try mixedTone(), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: name) }
        session.perform(.toggleSpectrogram)
        let selection = testAttenuation(channel: 1).selection
        session.setSpectrogramChannel(1, for: session.clip.sampleIdentity)
        session.selectSpectrum(selection, for: session.clip.sampleIdentity)

        // Host each real spectral sheet at the specified size. This allows shortcut discovery to inspect the
        // same accessibility controls that the window exposes during editing.
        func inspect<T: View>(_ sheet: T, targets: Set<ShortcutTarget>, name: String, size: NSSize) throws {
            let content = sheet.background(Color(nsColor: .windowBackgroundColor)).defaultAppStorage(defaults)
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(content))
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(size)
            let view = try #require(window.contentView)
            view.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: window)
            let discovered = Set(actions.map(\.target))
            #expect(targets.isSubset(of: discovered), "\(targets.subtracting(discovered).map(\.title))")
            #expect(!window.isVisible)
            try captureQualityWindow(window, name: name, appearance: .aqua)
            try captureQualityWindow(window, name: name + "-dark", appearance: .darkAqua)
        }

        try inspect(SpectrogramChannelSheet(session: session), targets: SpectrogramChannelSheet.shortcutTargets,
                    name: "spectrogram-channel", size: NSSize(width: 360, height: 125))
        try inspect(SpectralSelectionSheet(session: session), targets: SpectralSelectionSheet.shortcutTargets,
                    name: "spectral-selection", size: NSSize(width: 390, height: 420))
        try inspect(SpectralAttenuationSheet(session: session, selection: selection), targets: SpectralAttenuationSheet.shortcutTargets,
                    name: "spectral-attenuation", size: NSSize(width: 460, height: 515))
    }

    @Test func inspectorExposesMeasurementAndStableShortcutTargets() async throws {
        let (defaults, name) = try preferences()
        let samples = (0..<4_000).map { Float(0.5 * sin(2 * .pi * Double($0) / 64)) }
        let session = editor(try AudioClip(samples: [samples], sampleRate: 8_000), defaults: defaults)
        session.perform(.toggleSpectrogram)
        session.setSpectrogramProbe(.init(frame: 2_000, frequency: 125))
        let surface = SpectrogramInspector(session: session).background(Color(nsColor: .windowBackgroundColor)).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(surface))
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 390, height: 330))
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        let content = try #require(window.contentView)

        func readings() -> [String] {
            var pending: [AnyObject] = [content, window]
            var visited: [ObjectIdentifier: AnyObject] = [:]
            var result: [String] = []
            while let node = pending.popLast() {
                let identity = ObjectIdentifier(node)
                guard visited[identity] == nil else { continue }
                visited[identity] = node
                let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
                let value = (node as? NSObject).flatMap {
                    $0.responds(to: selector) ? $0.perform(selector)?.takeUnretainedValue() as? String : nil
                } ?? AUditControlString(node, "AXValue")
                let descriptor = ["AXRole", "AXIdentifier", "AXTitle", "AXDescription"].map {
                    AUditControlString(node, $0)
                }.joined(separator: " ")
                result.append(descriptor + " " + value)
                pending.append(contentsOf: AUditControlChildren(node).map { $0 as AnyObject })
            }
            return result
        }

        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            content.layoutSubtreeIfNeeded()
            if readings().contains(where: { $0.contains("dBFS") }) { break }
            await Task.yield()
        }
        let results = readings()
        #expect(results.contains { $0.contains("dBFS") }, "\(results)")
        let targets = Set(InterfaceShortcuts().controls(in: window).map(\.target))
        #expect(SpectrogramInspector.shortcutTargets.isSubset(of: targets))
        #expect(!window.isVisible)
        try captureQualityWindow(window, name: "spectrogram-inspector", appearance: .aqua)
    }

    private func find<View: NSView>(_ type: View.Type, in root: NSView, where matches: (View) -> Bool = { _ in true }) -> View? {
        if let found = root as? View, matches(found) { return found }
        for child in root.subviews {
            if let found = find(type, in: child, where: matches) { return found }
        }
        return nil
    }

    private func preferences() throws -> (UserDefaults, String) {
        let name = UUID().uuidString
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    private func editor(_ clip: AudioClip, defaults: UserDefaults) -> EditorSession {
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        return EditorSession(clip: clip, displayName: "Spectrum test", speech: speech, defaults: defaults)
    }

    private func mixedTone() throws -> AudioClip {
        var humAndTone = [Float]()
        var untouched = [Float]()
        for frame in 0..<16_000 {
            let time = Double(frame) / 8_000
            let hum = 0.4 * sin(2 * .pi * 62.5 * time)
            let tone = 0.21 * sin(2 * .pi * 500 * time)
            humAndTone.append(Float(hum + tone))
            untouched.append(Float(0.35 * sin(2 * .pi * 250 * time)))
        }
        var clip = try AudioClip(samples: [untouched, humAndTone], sampleRate: 8_000)
        clip.cuePoints = [.init(frame: 3_200, name: "Head"), .init(frame: clip.frameCount, name: "End")]
        return clip
    }

    private func testAttenuation(channel: Int) -> SpectralAttenuation {
        SpectralAttenuation(selection: SpectralSelection(frames: 4_000..<12_000, frequencies: 58...67), channel: channel, decibels: 20)
    }

    private func amplitude(_ clip: AudioClip, channel: Int, frames: Range<Int>, hz: Double) -> Double {
        let samples = clip.samples(channel: channel, in: frames)
        var real = 0.0
        var imaginary = 0.0
        for (offset, value) in samples.enumerated() {
            let angle = 2 * .pi * hz * Double(frames.lowerBound + offset) / clip.sampleRate
            real += Double(value) * cos(angle)
            imaginary += Double(value) * sin(angle)
        }
        return 2 * hypot(real, imaginary) / Double(samples.count)
    }
}

extension SpectrogramTests {
    @Test func findToneReadsChosenChannelAndRejectsSilence() async throws {
        let clip = try mixedTone()
        let voice = try await TonalPeak.strongest(in: clip, channel: 1, at: 0)
        #expect(abs(voice.frequency - 62.5) < 0.1)
        #expect(abs(voice.level - 20 * log10(0.4)) < 0.1)
        let other = try await TonalPeak.strongest(in: clip, channel: 0, at: clip.frameCount)
        #expect(abs(other.frequency - 250) < 0.1)
        let silence = try AudioClip.silence(frames: 4096, sampleRate: 8000, channels: 1)
        await #expect(throws: TimelineFailure.self) {
            try await TonalPeak.strongest(in: silence, channel: 0, at: 2000)
        }
    }

    @Test func selectedHarmonicsSuppressTwoTonesAndPreserveTheOtherChannel() async throws {
        let clip = try mixedTone()
        var action = testAttenuation(channel: 1)
        action.repair.harmonics = [1, 8]
        let result = try await action.apply(to: clip)
        let middle = 6000..<10000
        #expect(amplitude(result, channel: 1, frames: middle, hz: 62.5) < 0.06)
        #expect(amplitude(result, channel: 1, frames: middle, hz: 500) < 0.04)
        #expect(result.samples(channel: 0, in: 0..<16000) == clip.samples(channel: 0, in: 0..<16000))
        #expect(clip.cuePoints == result.cuePoints)
        action.repair.harmonics = [0, 1]
        #expect(!action.isValid(in: clip))
    }

    @Test func reconstructsAMissingToneFromTheTwoAdjacentWindows() async throws {
        let start = 8192, end = 16384
        let samples: [Float] = (0..<24576).map { frame in
            (start..<end).contains(frame) ? 0 : Float(0.4 * sin(2 * Double.pi * Double(frame) / 16))
        }
        let clip = try AudioClip(samples: [samples], sampleRate: 8000)
        let action = SpectralAttenuation(selection: .init(frames: start..<end, frequencies: 490...510),
                                         channel: 0, decibels: 60, repair: .init(reconstruct: true))
        let output = try await action.apply(to: clip)
        #expect(amplitude(output, channel: 0, frames: 10240..<14336, hz: 500) > 0.28)
        #expect(output.samples(channel: 0, in: 0..<start) == clip.samples(channel: 0, in: 0..<start))
        let preview = try await action.audition(.processed, in: clip, frames: 10111..<12345)
        #expect(preview.interleaved(0..<2234) == output.interleaved(10111..<12345))
        #expect(!action.isValid(in: clip.sliced(start..<end)))
    }

    @Test func driftTrackingFollowsAChirpAndPreviewMatchesApply() async throws {
        let data = (0..<40000).map { frame -> Float in
            let time = Double(frame) / 8000
            return Float(0.35 * sin(2 * Double.pi * (180 * time + 4 * time * time)))
        }
        let clip = try AudioClip(samples: [data], sampleRate: 8000)
        let action = SpectralAttenuation(selection: .init(frames: 800..<39000, frequencies: 174...190),
                                         channel: 0, decibels: 40, repair: .init(follow: true))
        let output = try await action.apply(to: clip)
        let preview = try await action.audition(.processed, in: clip, frames: 31020..<34000)
        #expect(output.interleaved(31020..<34000) == preview.interleaved(0..<2980))
        let residual = preview.interleaved(0..<2980).reduce(0) { $0 + $1 * $1 }
        #expect(sqrt(residual / 2980) < 0.04)
    }
}

extension SpectrogramTests {
    @Test func toneCommandSetsTheFrequencyFieldsWithoutChangingTheMarkedTime() async throws {
        let (defaults, name) = try preferences()
        let session = editor(try mixedTone(), defaults: defaults)
        session.perform(.toggleSpectrogram)
        session.setSpectrogramChannel(1, for: session.clip.sampleIdentity)
        session.select(4096..<12288)
        let sheet = SpectralSelectionSheet(session: session).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(sheet))
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 390, height: 360))
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }
        func action(_ id: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            return try #require(InterfaceShortcuts().controls(in: window).first {
                ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › spectralSelection." + id + " — Activate") == true
            })
        }
        try #require(try action("peak").perform())
        let deadline = ContinuousClock.now + .seconds(3)
        await Task.yield()
        while try !action("set").enabled, ContinuousClock.now < deadline { await Task.yield() }
        try captureQualityWindow(window, name: "spectral-tone", appearance: .aqua)
        try #require(try action("set").perform())
        let band = try #require(session.spectralSelection)
        #expect(band.frames == 4096..<12288)
        #expect(abs(band.frequencies.lowerBound - 58.59375) < 0.1)
        #expect(abs(band.frequencies.upperBound - 66.40625) < 0.1)
    }
}

extension SpectrogramTests {
    @Test func soloAndRemainderSumToTheOriginalAtTheSameSample() async throws {
        let source = try mixedTone()
        let request = testAttenuation(channel: 1)
        let range = request.selection.frames
        let solo = try await request.audition(.solo, in: source, frames: range)
        let remainder = try await request.audition(.remainder, in: source, frames: range)
        let samples = source.samples(channel: 1, in: range)
        let first = solo.samples(channel: 0, in: 0..<range.count)
        let second = remainder.samples(channel: 0, in: 0..<range.count)
        #expect(first.indices.allSatisfy { abs(first[$0] + second[$0] - samples[$0]) < 0.000001 })
        #expect(amplitude(solo, channel: 0, frames: 1_000..<7_000, hz: 62.5) > 0.38)
        #expect(amplitude(remainder, channel: 0, frames: 1_000..<7_000, hz: 62.5) < 0.01)
        #expect(amplitude(remainder, channel: 0, frames: 1_000..<7_000, hz: 500) > 0.2)
    }

    @Test func displayChangesKeepNarrowSelectionsInsideTheSourceAtNyquist() async throws {
        let (defaults, name) = try preferences()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(1_024, forKey: "spectrum.fft")
        defaults.set(75.0, forKey: "spectrum.overlap")
        defaults.set(30_000.0, forKey: "spectrum.high")
        defaults.set(false, forKey: "spectrum.logarithmic")
        defaults.set("Blackman", forKey: "spectrum.window")
        let options = SpectrogramOptions(defaults)
        for rate in [8_000.0, 48_000.0] {
            let axis = SpectrogramFrequencyAxis(rate: rate, options: options)
            #expect(axis.adjusted && axis.frequency(at: 0) == rate / 2)
            #expect(axis.frequency(at: 0.5) == (axis.minimum + axis.maximum) / 2)
            #expect(options.hop(rate: rate) == 256)
            let band = SpectralSelection(frames: 0..<1, frequencies: (rate / 2 - 0.5)...(rate / 2))
            let limits = SpectralLimits(selection: band, rate: rate, channel: 0, options: options)
            #expect(limits.bins(size: 1_024) == 512...512)
            #expect(limits.warning != nil)
            let tone = (0..<4_096).map { Float(0.5 * sin(2 * .pi * Double($0) * 511 / 1024)) }
            let clip = try AudioClip(samples: [tone], sampleRate: rate)
            let probe = SpectrogramProbe(frame: 2_048, frequency: rate * 511 / 1024)
            let reading = try await SpectrogramMeasurement.measure(probe, in: clip, channel: 0, options: options)
            #expect(reading.frequency == probe.frequency)
            #expect(abs(reading.level + 6.02) < 2)
            let image = try await SpectrogramCache.shared.image(for: .init(clip: clip, frames: 0..<4096, channel: 0,
                width: 20, options: options), in: clip)
            #expect(image.width == 20)
        }
    }

    @Test func changingFrequencyEdgeKeepsTheOtherThreeLimitsExact() throws {
        let selection = testAttenuation(channel: 1).selection
        let axis = SpectrogramFrequencyAxis(rate: 8_000)
        let scale = WaveformTimeScale(range: 0..<16_000, width: 640)
        let point = CGPoint(x: 320, y: axis.fraction(at: selection.frequencies.upperBound) * 240)
        let edge = try #require(SpectralEdge.nearest(to: point, selection: selection, scale: scale, axis: axis, height: 240))
        let result = edge.moving(selection, frame: 8_000, frequency: 75)
        #expect(result.frames == selection.frames)
        #expect(result.frequencies == 58...75)
    }
}
