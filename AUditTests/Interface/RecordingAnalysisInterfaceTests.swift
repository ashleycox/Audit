import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor
struct RecordingAnalysisInterfaceTests {
    @Test func noisePreviewSwitchesToRemovedAudioAtTheOriginalPosition() async throws {
        let domain = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(["profile": 2.0, "averaging": 0.02, "fftSize": 256.0],
                     forKey: "effect.last." + WaveEffect.noise.rawValue)
        let samples = (0..<4096).map { Float(0.1 * sin(2 * .pi * 220 * Double($0) / 8_000)) }
        let audio = try AudioClip(samples: [samples], sampleRate: 8_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: audio, displayName: "Frequency sweep", speech: speech, defaults: defaults, audio: SilentPlayback())
        editor.select(0..<audio.frameCount)
        let player = SilentPlayback(), audition = EffectAudition(player: player)
        let view = EffectEditor(effect: .basic(.noise), editor: editor, named: nil, audition: audition) {}
        let panel = window(view, width: 540, height: 610)
        defer { audition.stop(); editor.close(); panel.close() }
        // Resolve each choice from the hosted effect editor so the comparison reaches the visible actions and
        // checks the resulting playback at the existing position.
        for label in ["Play Original", "Play Removed Noise", "Preview"] {
            panel.contentView?.layoutSubtreeIfNeeded()
            let button = try #require(InterfaceShortcuts().controls(in: panel).first { $0.target.title.hasSuffix(label + " — Activate") })
            var started = false
            player.didStart = { started = true }
            try #require(button.perform())
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            while !started && audition.error == nil && ContinuousClock.now < deadline { await Task.yield() }
            try #require(started, "\(audition.error ?? "No preview started")")
            if label == "Play Original" { player.elapsedFrames = 120 }
            else { #expect(player.currentFrame == 120) }
            if label == "Play Removed Noise" { #expect(audition.mode == .alternateNoiseOutput) }
        }
        #expect(editor.clip.sampleIdentity == audio.sampleIdentity)
        try captureQualityWindow(panel, name: "noise-comparison", appearance: .darkAqua)
    }

    @Test func levelAndEqualizerGraphsExposeTheMeasuredUnits() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let samples = (0..<8000).map { Float(0.3 * Double($0) / 8000 * sin(0.1 * Double($0))) }
        let audio = try AudioClip(samples: [samples], sampleRate: 8000)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 0..<8000, channels: [0], settings: .init(defaults: defaults))
        let descriptor = AudioSeriesDescriptor(title: "Recording level", xLabel: "Seconds", yLabel: "RMS",
                                               points: report.envelope.map { EnvelopePoint(Double($0.range.lowerBound) / 8000, $0.rms) }).makeChartDescriptor()
        #expect(descriptor.series.first?.dataPoints.count == report.envelope.count)
        let panel = window(RecordingLevelGraph(report: report).padding(), width: 360, height: 200)
        defer { panel.close() }
        try captureQualityWindow(panel, name: "level-small", appearance: .aqua)
        panel.setContentSize(.init(width: 720, height: 275))
        try captureQualityWindow(panel, name: "level-wide", appearance: .darkAqua)

        let settings = EffectDefinition.catalog(.equalizer).defaults(channels: 1).merging(["band_1000": 6.0]) { _, value in value }
        let response = window(EffectResponseReadout(effect: .catalog(.equalizer), settings: settings, rate: 48_000, frames: 48000).padding(),
                              width: 520, height: 250)
        defer { response.close() }
        response.contentView?.layoutSubtreeIfNeeded()
        let expand = try #require(InterfaceShortcuts().controls(in: response).first { $0.target.title.contains("Inspect EQ Gain") })
        try #require(expand.perform())
        response.contentView?.layoutSubtreeIfNeeded()
        #expect(InterfaceShortcuts().controls(in: response).contains { $0.target.title.contains("Frequency") })
        try captureQualityWindow(response, name: "equalizer", appearance: .aqua)
        let fade = window(EffectResponseReadout(effect: .basic(.fadeIn), settings: ["fromGain": -160, "toGain": 0],
                                                rate: 48000, frames: 48001).padding(), width: 380, height: 250)
        defer { fade.close() }
        fade.contentView?.layoutSubtreeIfNeeded()
        let inspectFade = try #require(InterfaceShortcuts().controls(in: fade).first { $0.target.title.contains("Inspect Fade Gain") })
        try #require(inspectFade.perform())
        fade.contentView?.layoutSubtreeIfNeeded()
        #expect(InterfaceShortcuts().controls(in: fade).contains { $0.target.title.contains("Position in selection") })
        try captureQualityWindow(fade, name: "fade", appearance: .darkAqua)
    }

    @Test func measuredEQInspectorHasAKeyboardPositionAndReportsActualBandChanges() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let samples = (0..<5000).map { Float(0.3 * sin(2 * .pi * 1000 * Double($0) / 16000)) }
        let clip = try AudioClip(samples: [samples], sampleRate: 16000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: clip, displayName: "EQ", speech: speech, defaults: defaults, audio: SilentPlayback())
        editor.select(0..<clip.frameCount)
        let view = EqualizerBandInspector(editor: editor, effect: .parametric, settings: ["frequency": 1000, "gain": 6, "q": 2]).padding()
        let panel = window(view.frame(width: 440, height: 310, alignment: .topLeading), width: 440, height: 310)
        let host = try #require(panel.contentView)
        defer { panel.close(); editor.close() }
        panel.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts()
        let toggle = try #require(actions.controls(in: panel).first { $0.target.title.contains("Compare EQ Bands in Audio") })
        try #require(toggle.perform())
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(actions.controls(in: panel).contains { $0.target.title.contains("Window position") })
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        func hasResult(_ element: AnyObject) -> Bool {
            if AUditControlString(element, "AXIdentifier") == "effect.bands.result" { return true }
            let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
            if let object = element as? NSObject, object.responds(to: selector),
               let text = object.perform(selector)?.takeUnretainedValue() as? String,
               text.contains("Measured change in band energy") { return true }
            return AUditControlChildren(element).contains { hasResult($0 as AnyObject) }
        }
        while !hasResult(host) && ContinuousClock.now < deadline {
            await Task.yield()
            panel.contentView?.layoutSubtreeIfNeeded()
        }
        #expect(hasResult(host))
        try captureQualityWindow(panel, name: "measured-bands", appearance: .aqua)
    }

    @Test func qualityThresholdsAreSearchableAndHaveAssignableControls() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let entries = SettingEntry.catalogue(in: defaults)
        for (key, query) in [("analysis.quietLevelDB", "silence threshold"), ("analysis.dropoutMinimumMS", "microphone interruption"),
                             ("analysis.overloadMinimumFrames", "clipping threshold")] {
            #expect(entries.contains { $0.key == key && $0.matches(query) })
        }
        let panel = window(AnalysisSettings().defaultAppStorage(defaults), width: 580, height: 680)
        defer { panel.close() }
        panel.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: panel).map(\.target)
        for label in ["Quiet passage ceiling", "Minimum dropout", "Minimum consecutive full-scale frames"] {
            #expect(actions.contains { $0.title.localizedCaseInsensitiveContains(label) }, "Missing shortcut for \(label): \(actions.map(\.title))")
        }
        try captureQualityWindow(panel, name: "quality-settings", appearance: .aqua)
    }

    private func window(_ content: some View, width: CGFloat, height: CGFloat) -> NSWindow {
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
            .transaction { $0.animation = nil; $0.disablesAnimations = true }))
        panel.isReleasedWhenClosed = false
        panel.setContentSize(NSSize(width: width, height: height))
        return panel
    }

}

@MainActor func captureQualityWindow(_ window: NSWindow, name: String, appearance: NSAppearance.Name, includesTitlebar: Bool = false) throws {
    guard let directory = ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] else { return }
    window.appearance = NSAppearance(named: appearance)
    let view = try #require((includesTitlebar || window.windowController is SettingsWindowController) ? window.contentView?.superview : window.contentView)
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let image = NSImage(size: view.bounds.size, flipped: false) { rect in
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            rect.fill()
            bitmap.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        return true
    }
    let data = try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
    try data.write(to: URL(filePath: directory).appending(path: name + ".png"))
}
