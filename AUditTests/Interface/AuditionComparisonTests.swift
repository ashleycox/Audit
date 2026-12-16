import AppKit
import AudioToolbox
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct AuditionComparisonTests {
    @Test func resamplePreviewStartsAtTheSamePlayheadTime() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("playhead", forKey: "effectPreviewPosition")
        defaults.set(0.1, forKey: "effectPreviewSeconds")
        // The source switches from silence to a constant at half a second. Start the preview just past that
        // boundary so using raw frame counts after resampling would audition the silent side.
        let samples = Array(repeating: Float.zero, count: 4000) + Array(repeating: Float(0.25), count: 4000)
        let source = try AudioClip(samples: [samples], sampleRate: 8_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: source, displayName: "Rate test", speech: speech, defaults: defaults, audio: SilentPlayback())
        let player = SilentPlayback(), audition = EffectAudition(player: player)
        defer { audition.stop(); editor.close() }
        editor.select(0..<8000)
        editor.seek(to: 4500)
        let effect = EffectDefinition.catalog(.resample)
        let settings = ["rate": 16_000.0]
        await confirmation("Preview started") { started in
            player.didStart = { started() }
            audition.play(.processed, editor: editor, needsFullSelection: effect.needsFullSelectionForPreview(settings)) { input in
                try await effect.render(input, values: settings, clipboard: nil)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !player.isRunning && audition.error == nil && ContinuousClock.now < deadline { await Task.yield() }
        }
        #expect(player.clip.sampleRate == 16_000)
        #expect(player.clip.frameCount == 1600)
        let preview = player.clip.interleaved(0..<1600)
        #expect(preview.allSatisfy { abs($0 - 0.25) < 0.005 })
    }

    @Test func shortenedRightChannelPreviewUsesTheUntouchedLeftChannelAtTheOutputPosition() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("end", forKey: "effectPreviewPosition")
        defaults.set(0.5, forKey: "effectPreviewSeconds")
        let left = (0..<20).map { Float($0) / 32 }
        let right: [Float] = [0, 0, 0, 0, 0, 0, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0, 0, 0, 0, 0, 0, 0, 0]
        let source = try AudioClip(samples: [left, right], sampleRate: 10)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: source, displayName: "Two channels", speech: speech, defaults: defaults, audio: SilentPlayback())
        let player = SilentPlayback(), audition = EffectAudition(player: player)
        defer { audition.stop(); editor.close() }
        editor.select(2..<18)
        editor.setChannelScope(IndexSet(integer: 1))
        audition.inContext = true
        let effect = EffectDefinition.catalog(.trimSilence)
        let settings = ["keep": 0.0]
        await confirmation("Preview started") { started in
            player.didStart = { started() }
            audition.play(.processed, editor: editor, needsFullSelection: effect.needsFullSelectionForPreview(settings)) { input in
                try await effect.render(input, values: settings, clipboard: nil)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !player.isRunning && audition.error == nil && ContinuousClock.now < deadline { await Task.yield() }
        }
        #expect(audition.error == nil)
        #expect(player.clip.samples(channel: 0, in: 0..<5) == Array(left[3..<8]))
        #expect(player.clip.samples(channel: 1, in: 0..<5) == Array(repeating: 0.25, count: 5))
    }

    @Test(arguments: ["Match Volume", "Noise Reduction", "Compressor", "Compressor/Expander", "Multiband Compressor", "Noise Gate", "Echo", "Reverb", "Parametric EQ", "Frequency Blend"])
    func builtInEffectPanelsExposeNewControls(_ title: String) throws {
        let effect = try #require(EffectDefinition(title: title))
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings: [String: Double] = switch title {
        case "Noise Reduction": ["profile": 2]
        case "Echo": ["echoTiming": 1, "tail": 1]
        case "Compressor/Expander": ["compressMode": 3]
        case "Parametric EQ": ["bandCount": 2, "filterShape": 5, "eq.1.filterShape": 2, "eq.1.gain": 6]
        default: [:]
        }
        defaults.set(settings, forKey: "effect.last." + title)
        let audio = try AudioClip(samples: [[0.25, 0.5], [0.5, 0.25]], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Dialog test", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<2)
        let host = ShortcutSurface.hosting(EffectEditor(effect: effect, editor: editor, named: nil, audition: EffectAudition(player: SilentPlayback())) {})
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = title
        window.setContentSize(.init(width: 520, height: 540))
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window).map(\.target)
        let expected: String = switch title {
        case "Match Volume": "RMS measurement"
        case "Noise Reduction": "Spectral recovery (ms)"
        case "Compressor": "Detector"
        case "Compressor/Expander": "Mode"
        case "Multiband Compressor": "Processed mix (%)"
        case "Noise Gate": "Hysteresis (dB)"
        case "Echo": "Note length"
        case "Reverb": "Pre-delay (ms)"
        case "Parametric EQ": "Band 1 type"
        default: "FFT window (samples)"
        }
        #expect(actions.contains { $0.title.contains(expected + " —") }, "\(actions.map(\.title))")
        if title == "Match Volume" {
            try captureQualityWindow(window, name: "match-volume", appearance: .aqua)
            window.setContentSize(.init(width: 700, height: 580))
            try captureQualityWindow(window, name: "match-volume-dark", appearance: .darkAqua)
        }
        let base = title.replacing("/", with: "-")
        try capture(window, name: "\(base)-compact-light", size: .init(width: 520, height: 540), appearance: .aqua)
        try capture(window, name: "\(base)-wide-dark", size: .init(width: 700, height: 580), appearance: .darkAqua)
        if ["Noise Reduction", "Parametric EQ", "Multiband Compressor"].contains(title) {
            try capture(window, name: "\(base)-bottom", size: .init(width: 520, height: 540), appearance: .darkAqua, scrollToBottom: true)
        }
    }

    @Test func echoSourceLevelShortcutChangesTheAppliedSignal() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(["wet": 0.0], forKey: "effect.last.Echo")
        let audio = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Echo test", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<2)
        let host = ShortcutSurface.hosting(EffectEditor(effect: .basic(.echo), editor: editor, named: nil,
                                                        audition: EffectAudition(player: SilentPlayback())) {})
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Echo"
        window.setContentSize(.init(width: 520, height: 540))
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts(), store = ShortcutStore(defaults: defaults)
        let actions = router.controls(in: window)
        let increase = try #require(actions.first { $0.target.title.hasSuffix("Source level (%) — Increase") })
        try store.assign(.init("b", [.command, .option, .shift]), to: increase.target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option, .shift],
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "B",
                                                charactersIgnoringModifiers: "B", isARepeat: false, keyCode: 11))
        try #require(router.handle(event, store: store, keyWindow: window))
        let apply = try #require(actions.first { $0.target.title.hasSuffix("› Apply to Audio — Activate") })
        try #require(apply.perform())
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while editor.isBusy && ContinuousClock.now < deadline { await Task.yield() }
        let output = editor.clip.interleaved(0..<2)
        #expect(output[0] > 0.25)
        #expect(output[1] == 2 * output[0])
    }

    @Test func filterSheetDisablesApplyWhenAnEdgeExceedsNyquist() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(["rangeMode": 1.0, "fromHz": 200, "toHz": 5000], forKey: "effect.last.Bandpass")
        let audio = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 8_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Filter test", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<2)
        let host = ShortcutSurface.hosting(EffectEditor(effect: .catalog(.bandpass), editor: editor, named: nil,
                                                        audition: EffectAudition(player: SilentPlayback())) {})
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Bandpass"
        window.setContentSize(.init(width: 520, height: 540))
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: window)
        for title in ["Apply to Audio", "Preview"] {
            let action = try #require(controls.first { $0.target.title.hasSuffix("› " + title + " — Activate") })
            #expect(!action.perform())
        }
        try capture(window, name: "Bandpass-invalid-edge", size: .init(width: 520, height: 540), appearance: .darkAqua)
    }

    @Test func switchingTheEffectSheetPreservesPositionAndMatchesOnlyTheAudition() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // Half gain creates a known level difference between original and processed audio. This makes
        // preview-level matching observable while the clip and its committed gain stay independent.
        defaults.set(["value": 20 * log10(0.5)], forKey: "effect.last." + WaveEffect.gain.rawValue)
        let audio = try AudioClip(samples: [[Float](repeating: 0.25, count: 4800)], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Voice", speech: speech, defaults: defaults, audio: SilentPlayback())
        let player = SilentPlayback(), audition = EffectAudition(player: player)
        editor.select(0..<audio.frameCount)
        let host = ShortcutSurface.hosting(EffectEditor(effect: .basic(.gain), editor: editor, named: nil, audition: audition) {}.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { audition.stop(); editor.close(); window.close() }
        window.title = "Change Volume"
        window.setContentSize(.init(width: 530, height: 540))
        var starts = 0
        player.didStart = { starts += 1 }
        func activate(_ name: String) throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let action = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.hasSuffix(name + " — Activate") })
            try #require(action.perform())
        }
        func waitForStart(_ number: Int) async throws {
            let until = ContinuousClock.now.advanced(by: .seconds(5))
            while starts < number && audition.error == nil && ContinuousClock.now < until { await Task.yield() }
            try #require(starts == number, "Preview did not start: \(audition.error ?? "timed out")")
        }
        let store = ShortcutStore(defaults: defaults), router = InterfaceShortcuts()
        window.contentView?.layoutSubtreeIfNeeded()
        let switchTarget = try #require(router.controls(in: window).first { $0.target.title.hasSuffix("Switch A/B — Activate") }?.target)
        try store.assign(.init("b", [.command, .option, .shift]), to: switchTarget)
        let binding = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option, .shift], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "B", charactersIgnoringModifiers: "B", isARepeat: false, keyCode: 11))
        // Merely selecting a source must be silent. Preview uses that
        // source and A/B switches it without losing the listening point.
        try activate("› Original")
        await Task.yield()
        #expect(audition.mode == nil && starts == 0)
        try activate("Match preview loudness")
        try activate("› Preview")
        try await waitForStart(1)
        #expect(audition.mode == .original)
        player.elapsedFrames = 731
        try #require(router.handle(binding, store: store, keyWindow: window))
        try await waitForStart(2)
        #expect(audition.mode == .processed && player.currentFrame == 731)
        #expect(abs(player.clip.interleaved(0..<1)[0] - 0.25) < 1e-6)
        try capture(window, name: "effect-light", size: .init(width: 520, height: 430), appearance: .aqua)
        try capture(window, name: "effect-dark", size: .init(width: 680, height: 540), appearance: .darkAqua)
        player.elapsedFrames = 96
        try activate("› Original")
        try await waitForStart(3)
        #expect(audition.mode == .original && player.currentFrame == 827)
        try activate("Play Original")
        #expect(audition.mode == nil && !player.isRunning)
        try activate("Apply to Audio")
        let until = ContinuousClock.now.advanced(by: .seconds(5))
        while editor.waveformRevision == 0 && ContinuousClock.now < until { await Task.yield() }
        #expect(abs(editor.clip.interleaved(0..<1)[0] - 0.125) < 1e-6)
    }

    @Test func emptyChainWindowsExposeComparisonAndDisableSwitching() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let audio = try AudioClip(samples: [[0.25, 0.5], [0.5, 0.25]], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Room tone", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<2)
        let builtIn = NSWindow(contentViewController: ShortcutSurface.hosting(ChainForm(editor: editor) {}.background(Color(nsColor: .windowBackgroundColor))))
        builtIn.isReleasedWhenClosed = false
        defer { builtIn.close() }
        builtIn.title = "Effect Chain"
        builtIn.setContentSize(.init(width: 580, height: 530))
        let preview = PluginAudition(audio: audio, channels: [0], options: .init(defaults: defaults))
        let controller = PluginWindows.shared.controller(for: [], title: "Selection Plug-in Chain", preview: preview) { _ in }
        let plugIns = try #require(controller.window)
        defer { plugIns.close() }
        for window in [builtIn, plugIns] {
            window.contentView?.layoutSubtreeIfNeeded()
            let controls = InterfaceShortcuts().controls(in: window)
            let comparison = try #require(controls.first { $0.target.title.hasSuffix("Switch A/B — Activate") })
            #expect(!comparison.perform())
            #expect(controls.contains { $0.target.title.hasSuffix("Match preview loudness — Activate") })
        }
        try capture(builtIn, name: "builtin-chain", size: .init(width: 580, height: 530), appearance: .aqua)
        try capture(plugIns, name: "plugin-chain", size: .init(width: 480, height: 350), appearance: .darkAqua)
    }

    @Test func matchingAQuietShortPassageUsesBothSidesOfTheComparison() async throws {
        let source = try AudioClip(samples: [[0, 0.0001, -0.0001]], sampleRate: 48_000)
        let loud = try AudioEffects.gain(source, decibels: 20)
        let matched = try await AuditionPlayback.match(loud, to: source)
        #expect(abs(matched.interleaved(0..<3)[1] - source.interleaved(0..<3)[1]) < 1e-12)
    }

    @Test func openingASurroundWaveUsesItsSpeakerMaskForExportAndProjectPlayback() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        // WAVEFORMATEXTENSIBLE, 5.1 PCM, with one frame of dialogue on the centre channel.
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(72))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(40)); append(UInt16(0xfffe)); append(UInt16(6))
        append(UInt32(48_000)); append(UInt32(48_000 * 12)); append(UInt16(12)); append(UInt16(16))
        append(UInt16(22)); append(UInt16(16)); append(UInt32(63))
        data.append(contentsOf: [1, 0, 0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113])
        data.append(contentsOf: "data".utf8)
        append(UInt32(12))
        for value: Int16 in [0, 0, 8192, 0, 0, 0] { append(value) }
        try data.write(to: url)
        let clip = try AudioFiles.read(url)
        let labels = try #require(StereoDownmix.labels(clip))
        #expect(labels[2] == kAudioChannelLabel_Center && labels[3] == kAudioChannelLabel_LFEScreen)
        var settings = EncoderSettings(encoding: .wave)
        settings.channels = 2
        let pair = try settings.prepare(clip).interleaved(0..<1)
        #expect(pair[0] == pair[1] && pair[0] > 0)
        let two = try clip.selectingChannels([2, 3])
        let solo = try settings.prepare(two).interleaved(0..<1)
        #expect(solo[0] == solo[1] && solo[0] > 0)
        let id = UUID()
        let track = TimelineTrack(name: "Dialogue", regions: [.init(asset: id, name: "Centre", start: 0, source: 0..<1)], format: .stereo)
        let mix = try await TimelineMixer.render(TimelineProject(tracks: [track], assets: [id: clip]))
        #expect(mix.interleaved(0..<1) == pair)
    }

    @Test func aStereoMicrophonePairCanBeReroutedWithoutChangingItsChannelCount() async throws {
        let audio = try AudioClip(samples: [[0.25], [0.5]], sampleRate: 48_000)
        var options = EncoderSettings(encoding: .wave)
        options.channels = 2
        // Keep a stereo destination but disable the first microphone and send the second to both sides. This
        // checks a routing change that a simple channel-count comparison would miss.
        options.stereoRouting = [.off, .both]
        let preview = try await DownmixInput(clip: audio, range: 0..<1, channels: [0, 1]).audition(options)
        #expect(preview.interleaved(0..<1) == [0.5, 0.5])
        #expect(try options.prepare(audio).interleaved(0..<1) == preview.interleaved(0..<1))
    }

    @Test func downmixControlsExposeEverySourceInTheHighlightedFormat() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var audio = try AudioClip(samples: Array(repeating: [0.25], count: 6), sampleRate: 48_000)
        audio.sourceFormat = .init(fileExtension: "wav", formatID: 0, bits: 24, floatingPoint: false,
                                   metadata: [:], channelLayout: StereoDownmix.standardFileLayout(channels: 6))
        let options = MultipleExportOptions(source: .waveform(audio, 0..<1, Array(0..<6)), name: "Room", initial: .sound, folder: nil, defaults: defaults)
        options.settings[.wave]?.channels = 2
        let view = ExportDownmixControls(options: options, codec: .wave).padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Export Encoder Settings"
        window.setContentSize(.init(width: 390, height: 320))
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts()
        let assign = try #require(controls.controls(in: window).first { $0.target.title.hasSuffix("Assign input channels manually — Activate") })
        #expect(assign.perform())
        #expect(options.settings[.wave]?.stereoRouting == [.left, .right, .both, .off, .left, .right])
        window.contentView?.layoutSubtreeIfNeeded()
        let targets = controls.controls(in: window).map(\.target.title)
        #expect(targets.contains { $0.contains("Channel 6") }, "\(targets)")
        #expect(targets.contains { $0.hasSuffix("Audition Stereo Downmix — Activate") })
        try capture(window, name: "routing-light", size: .init(width: 390, height: 300), appearance: .aqua)
        try capture(window, name: "routing-dark", size: .init(width: 500, height: 365), appearance: .darkAqua)
    }

    private func capture(_ window: NSWindow, name: String, size: NSSize, appearance: NSAppearance.Name, scrollToBottom: Bool = false) throws {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_REFINEMENT_IMAGES"] else { return }
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(size)
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        if scrollToBottom {
            func scroll(_ parent: NSView) -> NSScrollView? {
                if let view = parent as? NSScrollView { return view }
                return parent.subviews.lazy.compactMap(scroll).first
            }
            if let scrollView = scroll(view), let document = scrollView.documentView {
                let clip = scrollView.contentView
                let bottom = document.isFlipped ? max(0, document.frame.maxY - clip.bounds.height) : document.frame.minY
                clip.scroll(to: .init(x: clip.bounds.minX, y: bottom))
                scrollView.reflectScrolledClipView(clip)
                view.layoutSubtreeIfNeeded()
            }
        }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // An offscreen view omits its window's backing layer, including behind native buttons.
        let flattened = NSImage(size: view.bounds.size, flipped: false) { rect in
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                rect.fill()
                bitmap.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            }
            return true
        }
        let tiff = try #require(flattened.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: URL(filePath: folder).appending(path: name + ".png"))
    }
}

extension AuditionComparisonTests {
    @Test func comparisonOptionsControlOnlyTheListeningRangeAndLevel() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("end", forKey: "effectPreviewPosition")
        defaults.set(1.0, forKey: "effectPreviewSeconds")
        var options = EffectPreviewOptions(defaults: defaults)
        #expect(options.outputRange(input: 100, output: 220, rate: 80, playhead: 0) == 140..<220)
        options.tail = .include
        #expect(options.outputRange(input: 100, output: 220, rate: 80, playhead: 0) == 20..<220)
        options.tail = .trim
        #expect(options.outputRange(input: 100, output: 220, rate: 80, playhead: 0) == 20..<100)
        let first = try AudioClip(samples: [[0.25, 0.25, 0.25, 0.25]], sampleRate: 48000)
        let second = try AudioClip(samples: [[0.5, 0, 0, 0]], sampleRate: 48000)
        let peak = try await AuditionPlayback.matching(second, to: first, basis: .peak)
        let rms = try await AuditionPlayback.matching(second, to: first, basis: .rms)
        #expect(abs(peak.audio.interleaved(0..<1)[0] - 0.25) < 1e-6)
        #expect(rms.audio.interleaved(0..<4) == second.interleaved(0..<4))
        defaults.removeObject(forKey: "effectPreviewPosition")
        defaults.removeObject(forKey: "effectPreviewSeconds")
        try inspectEditSheet(EffectsSettings(defaults: defaults).defaultAppStorage(defaults), "settings-effects", 680, 656)
    }
}

extension AuditionComparisonTests {
    @Test func effectSheetActionsStayVisibleWhenComparing() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: source, displayName: "audit-demo.wav", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<source.frameCount)
        let sheets: [(String, EffectDefinition, CGFloat?)] = [
            ("change-volume", .basic(.gain), nil), ("fade-in", .basic(.fadeIn), 403),
            ("pitch", .catalog(.pitch), 372), ("restoration", .catalog(.restoreGaps), 432),
            ("equalizer", .catalog(.equalizer), 702)
        ]
        for (name, effect, height) in sheets {
            let audition = EffectAudition(player: SilentPlayback(), defaults: defaults)
            let panel = NSWindow(contentViewController: ShortcutSurface.hosting(
                EffectEditor(effect: effect, editor: editor, named: nil, audition: audition) {}
                    .defaultAppStorage(defaults), sizing: height == nil ? nil : []))
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            panel.title = effect.title
            if let height {
                panel.setContentSize(.init(width: 620, height: height))
            } else {
                let size = try #require(panel.contentView?.fittingSize)
                #expect((450...540).contains(size.width) && (170...300).contains(size.height))
                panel.setContentSize(size)
            }
            panel.contentView?.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: panel)
            #expect(actions.contains { $0.target.title.contains("Listening Options") }, "\(actions.map(\.target.title))")
            #expect(actions.contains { $0.target.title.contains("Apply to Audio") && $0.enabled })
            try captureQualityWindow(panel, name: name, appearance: .aqua)
            try captureQualityWindow(panel, name: name + "-dark", appearance: .darkAqua)
        }
        try inspectEditSheet(ChainForm(editor: editor) {}.defaultAppStorage(defaults), "effect-chain", 610, 510)
    }
}

extension AuditionComparisonTests {
    private struct TestDisclosure: View {
        let route: ShortcutTarget
        let disabled: Bool
        let action: () -> Void
        @State private var open = false

        var body: some View {
            VStack {
                Button("Additional Options") { open.toggle() }
                    .revealShortcuts([route], whenExpanded: $open)
                if open {
                    Button("Adjust", action: action)
                        .accessibilityIdentifier("processing.test").disabled(disabled)
                }
            }.shortcutScope("Test disclosure")
        }
    }

    @Test(arguments: [false, true])
    func assignedActionOpensDisclosureAndRechecksItsEnabledState(disabled: Bool) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let target = ShortcutTarget(kind: "control", context: "Test disclosure", name: "processing.test", action: "Activate")
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("q"), to: target, replacingConflict: true)
        var calls = 0
        let fixture = TestDisclosure(route: target, disabled: disabled) { calls += 1 }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(fixture))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts()
        #expect(!router.visibleControls(in: window).contains { $0.target == target })
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                                               isARepeat: false, keyCode: 12))
        try #require(router.handle(key, store: store, keyWindow: window))
        await ShortcutDisclosure.pending(in: window)?.value
        #expect(router.visibleControls(in: window).contains { $0.target == target && $0.enabled != disabled })
        #expect(calls == (disabled ? 0 : 1))
    }
}

extension AuditionComparisonTests {
    @Test func aHiddenCompressorParameterCanBeFocusedCorrectedResetAndApplied() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let clip = try AudioClip(samples: [[0.25, 0.5, 0.4], [0.5, 0.4, 0.3]], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<3)
        let model = EffectAudition(player: SilentPlayback(), defaults: defaults)
        let form = EffectEditor(effect: .basic(.compressor), editor: editor, named: nil, audition: model) {}
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(form.defaultAppStorage(defaults), sizing: []))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.title = "Compressor"
        panel.setContentSize(.init(width: 520, height: 510))
        panel.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts(), store = ShortcutStore(defaults: defaults)
        func target(_ id: String, _ verb: String = "Activate") -> ShortcutTarget {
            .init(kind: "control", context: "Compressor", name: id, action: verb)
        }
        let focus = target("effectParameter.knee.entry", "Focus")
        try store.assign(.init("q"), to: focus, replacingConflict: true)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                                                 isARepeat: false, keyCode: 12))
        try #require(router.handle(event, store: store, keyWindow: panel))
        await ShortcutDisclosure.pending(in: panel)?.value
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(router.visibleControls(in: panel).contains { $0.target == focus }, "\(router.visibleControls(in: panel).map(\.target.title))")
        let field = try #require(panel.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("1.2oops", replacementRange: field.selectedRange())
        await Task.yield()
        panel.contentView?.layoutSubtreeIfNeeded()
        let disabled = router.visibleControls(in: panel)
        #expect(disabled.contains { $0.target == target("Apply") && !$0.enabled })
        #expect(disabled.contains { $0.target == target("effect.preview") && !$0.enabled })
        #expect(editor.waveformRevision == 0)
        try captureQualityWindow(panel, name: "compressor-invalid", appearance: .aqua)
        field.selectAll(nil)
        field.insertText("6", replacementRange: field.selectedRange())
        await Task.yield()
        panel.contentView?.layoutSubtreeIfNeeded()
        let action = try #require(router.visibleControls(in: panel).first { $0.target == target("processing.reset.knee") })
        try #require(action.enabled && action.perform())
        await Task.yield()
        panel.setContentSize(.init(width: 630, height: 532))
        panel.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(panel, name: "compressor-options", appearance: .aqua)
        try captureQualityWindow(panel, name: "compressor-options-dark", appearance: .darkAqua)
        let apply = try #require(router.visibleControls(in: panel).first { $0.target == target("Apply") })
        try #require(apply.enabled && apply.perform())
        let finished = ContinuousClock.now.advanced(by: .seconds(4))
        while editor.isBusy && ContinuousClock.now < finished { await Task.yield() }
        #expect(editor.waveformRevision == 1)
        #expect(defaults.dictionary(forKey: "effect.last.Compressor")?["knee"] as? Double == 0)
    }

    @Test func processingNumbersAcceptLocalDecimalsWithoutConvertingIncompleteInputToZero() {
        let french = Locale(identifier: "fr_FR")
        #expect(ProcessingNumber.parse(" −3,75 ", locale: french) == -3.75)
        #expect(ProcessingNumber.parse("2.5", locale: french) == 2.5)
        for invalid in ["", "-", "NaN", "Inf", "1e", "3.5dB"] {
            #expect(ProcessingNumber.parse(invalid, locale: french) == nil)
        }
    }
}

extension AuditionComparisonTests {
    /// Work through the real sheet so a stale numeric draft cannot escape
    /// into an audition, a saved preset or a destructive edit.
    @Test func envelopeFieldsKeepTheirPointWhileAnEditIsIncomplete() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let effect = EffectDefinition.catalog(.spectrum)
        defaults.set("last", forKey: "effect.start." + effect.title)
        defaults.set(["dynamicSpectrum": 1.0], forKey: "effect.last." + effect.title)
        let audio = try AudioClip.silence(frames: 8192, sampleRate: 48_000, channels: 2)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Demo", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<audio.frameCount)
        let view = EffectEditor(effect: effect, editor: editor, named: nil, audition: EffectAudition(player: SilentPlayback())) {}
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = effect.title
        window.setContentSize(.init(width: 560, height: 720))
        let router = InterfaceShortcuts()
        func action(_ name: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let controls = router.controls(in: window)
            return try #require(controls.first {
                $0.target.controlName == name && ($0.target.controlAction == "Focus" || $0.target.controlAction == "Activate")
            }, "\(controls.map(\.target.title))")
        }
        try #require(action("spectrumKeyframe.add").perform())
        await Task.yield()
        try captureQualityWindow(window, name: "spectrum-curve", appearance: .aqua)
        for (name, draft) in [("spectrumKeyframe.time", "100"), ("effectCurve.level", "-"),
                              ("effectCurve.position", "0"), ("effectCurve.graphMin", "31")] {
            try #require(action(name).perform())
            await ShortcutDisclosure.pending(in: window)?.value
            let field = try #require(window.firstResponder as? NSTextView)
            field.selectAll(nil)
            field.insertText(draft, replacementRange: field.selectedRange())
            await Task.yield()
            #expect(try !action("Apply").enabled)
            #expect(try !action("effect.preview").enabled)
            #expect(try !action("spectrumKeyframe.remove").enabled)
            if name == "effectCurve.graphMin" {
                window.setContentSize(.init(width: 520, height: 540))
                try captureQualityWindow(window, name: "spectrum-curve-unfinished", appearance: .darkAqua)
            }
            try #require(action("processing.reset." + name).perform())
            await Task.yield()
            #expect(try action("Apply").enabled)
            #expect(try action("spectrumKeyframe.remove").enabled)
        }
    }

    @Test func clipboardOverlapResetRestoresAUsableJoinAndDisabledApplyPreservesAudio() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = try AudioClip.silence(frames: 16_000, sampleRate: 8_000, channels: 1)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Demo", speech: speech, defaults: defaults, audio: SilentPlayback())
        let prior = EditorSession.clipboard
        defer { editor.close(); EditorSession.clipboard = prior }
        editor.select(0..<audio.frameCount)
        EditorSession.clipboard = audio
        let view = CrossfadeSheet(session: editor)
        let host = ShortcutSurface.hosting(view)
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(host.view.fittingSize)
        let router = InterfaceShortcuts()
        func action(_ name: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let controls = router.controls(in: window)
            return try #require(controls.first {
                $0.target.controlName == name && ($0.target.controlAction == "Focus" || $0.target.controlAction == "Activate")
            }, "\(controls.map(\.target.title))")
        }
        try captureQualityWindow(window, name: "clipboard-crossfade", appearance: .aqua)
        try #require(action("Overlap in seconds").perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("3", replacementRange: field.selectedRange())
        await Task.yield()
        #expect(try !action("crossfade.preview").enabled)
        #expect(try !action("Apply").perform())
        #expect(editor.clip.frameCount == audio.frameCount)
        window.setContentSize(.init(width: 410, height: 270))
        try captureQualityWindow(window, name: "clipboard-crossfade-invalid", appearance: .darkAqua)
        try #require(action("processing.reset.clipboardOverlap").perform())
        await Task.yield()
        try #require(action("Apply").perform())
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.isBusy && ContinuousClock.now < deadline { await Task.yield() }
        #expect(editor.clip.frameCount == 24_000)
        #expect(editor.selection == 0..<24_000)
    }
}

extension AuditionComparisonTests {
    /// Opening a named chain through Run Command uses the same draft and
    /// library as choosing its name in the sheet. No audio changes on open.
    @Test func openingANamedChainEditsTheChosenStepsAndAppliesOnlyOnRequest() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let effect = EffectDefinition.basic(.gain)
        let half = BuiltInStep(title: effect.title, values: ["value": -6.020599913279624])
        ProjectEffectLibrary.saveChain([half], named: "Half volume", in: defaults)
        let audio = try AudioClip(samples: [[0.5, -0.25, 0.75, -0.5]], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "audit-demo.wav", speech: speech,
                                   defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(1..<3)
        var closed = false
        let form = ChainForm(editor: editor, presetName: "Half volume") { closed = true }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(form.defaultAppStorage(defaults), sizing: []))
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 660, height: 485))
        defer { window.close() }
        await Task.yield()
        func operation(_ name: String, _ verb: String = "Activate") throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let target = ShortcutTarget(kind: "control", context: "Effect Chain", name: name, action: verb)
            let actions = InterfaceShortcuts().controls(in: window)
            return try #require(actions.first { $0.target == target })
        }
        #expect(try operation("effectParameter.value.entry", "Focus").enabled)
        #expect(try operation("effectParameter.value.slider", "Increase").enabled)
        #expect(try operation("Chain steps", "Focus").enabled)
        #expect(try operation("processing.reset.value").enabled)
        #expect(!closed && editor.waveformRevision == 0)
        try captureQualityWindow(window, name: "chain-loaded", appearance: .aqua)
        try captureQualityWindow(window, name: "chain-loaded-dark", appearance: .darkAqua)
        // Save only the selected step into the normal effect library.
        // The chain name and all values must remain intact.
        try #require(operation("processing.stepName", "Focus").perform())
        let entry = try #require(window.firstResponder as? NSTextView)
        entry.selectAll(nil)
        entry.insertText("Half level", replacementRange: entry.selectedRange())
        await Task.yield()
        try #require(operation("processing.saveStep").perform())
        await Task.yield()
        #expect(ProjectEffectLibrary.writable(effect, in: defaults)["Half level"] == half.values)
        #expect(try operation("processing.removeStep").enabled)
        #expect(ProjectEffectLibrary.chains(in: defaults)["Half volume"] == [half])
        let apply = try operation("Apply Chain")
        try #require(apply.enabled && apply.perform())
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while editor.isBusy, ContinuousClock.now < deadline { await Task.yield() }
        #expect(closed)
        #expect(editor.clip.interleaved(0..<4) == [0.5, -0.125, 0.375, -0.5])
        #expect(editor.selection == 1..<3)
    }

    @Test func removingAProjectChainRevealsTheInheritedDefinitionAndKeepsOtherNames() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let original = [BuiltInStep(title: WaveEffect.gain.rawValue, values: ["value": 2])]
        let attached = [BuiltInStep(title: WaveEffect.gain.rawValue, values: ["value": 3])]
        ProjectEffectLibrary.saveChain(original, named: "Interview", in: defaults)
        let project = ProjectPreferences(application: defaults, suite: domain)
        ProjectEffectLibrary.saveChain(attached, named: "Interview", in: project.defaults)
        ProjectEffectLibrary.saveChain(attached, named: "Music", in: project.defaults)
        #expect(ProjectEffectLibrary.chains(in: project.defaults)["Interview"] == attached)
        ProjectEffectLibrary.removeChain("Interview", in: project.defaults)
        #expect(ProjectEffectLibrary.chains(in: project.defaults)["Interview"] == original)
        #expect(ProjectEffectLibrary.writableChains(in: project.defaults) == ["Music": attached])
        #expect(ProjectEffectLibrary.chains(in: defaults) == ["Interview": original])
    }
}


extension AuditionComparisonTests {
    @Test func selectionPluginOpensWithTheRequestedInsertAndAppliesOnlyOnCommand() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 2)
        let preview = PluginAudition(audio: source, channels: [0, 1], options: .init(defaults: defaults))
        let insert = PluginInsert(descriptor: .init(name: "High-pass Filter", manufacturer: "Apple",
            type: kAudioUnitType_Effect, subtype: kAudioUnitSubType_HighPassFilter, vendor: kAudioUnitManufacturer_Apple))
        var saved: [PluginInsert] = []
        let controller = PluginWindows.shared.controller(for: [insert], title: "Selection Plug-in Chain",
            preview: preview, defaults: defaults) { saved = $0 }
        let panel = try #require(controller.window as? NSPanel)
        defer { panel.close() }
        #expect(!panel.isFloatingPanel)
        panel.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: panel)
        #expect(controls.contains { $0.target.controlName == "Open Plug-in Editor" && $0.enabled })
        #expect(controls.contains { $0.target.controlName == "plugInChain.preview" && $0.enabled })
        #expect(saved.isEmpty)
        try captureQualityWindow(panel, name: "selection-insert", appearance: .aqua)
        try captureQualityWindow(panel, name: "selection-insert-dark", appearance: .darkAqua)
        let apply = try #require(controls.first { $0.target.controlName == "Apply" })
        #expect(apply.perform())
        #expect(saved == [insert])
    }
}
