import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct PeakReadoutTests {
    @Test func reportsFirstLoudestFrameWithinChosenRangeAndChannels() async throws {
        let clip = try AudioClip(samples: [[1, 0.125, 0.25, -0.5, 1], [1, -0.5, -0.25, 0.25, 1]],
                                 sampleRate: 48_000)
        // The full-scale frames sit outside the selection. Inside it, both channels reach the same absolute
        // peak at different frames, so limiting the channel set changes which peak is reported.
        let values = try await SoundAnalysis.statistics(clip, range: 1..<4)
        #expect(SelectionPeakReadout.describe(values, channels: [0, 1], rate: clip.sampleRate).contains("frame 1, channel 2"))
        #expect(SelectionPeakReadout.describe(values, channels: [0], rate: clip.sampleRate).contains("frame 3, channel 1"))
        let silent = try AudioClip.silence(frames: 8, sampleRate: 48_000, channels: 1)
        let silence = try await SoundAnalysis.statistics(silent, range: 2..<7)
        #expect(SelectionPeakReadout.describe(silence, channels: [0], rate: silent.sampleRate) == "Silence (−∞ dBFS)")
    }

    @Test func copyShortcutsUseTheSourceChannelEvenWhenTheRankingIsReversed() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let scope = WaveEffect.normalize.rawValue
        let rows = [
            SelectionPeakReadout.PeakRow(id: 1, time: "0:03.500", level: "−1.20 dBFS"),
            SelectionPeakReadout.PeakRow(id: 0, time: "0:05.000", level: "−4.75 dBFS")
        ]
        // Keep the system pasteboard untouched during background runs.
        var copied: [String] = []
        let view = ChannelPeakRanking(rows: rows) { copied.append($0) }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = scope
        window.setContentSize(.init(width: 460, height: 96))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts()
        let controls = Set(router.controls(in: window).map(\.target))
        for (id, key, code) in [("0.copyTime", "b", UInt16(11)), ("1.copyMaximum", "i", 34)] {
            let target = ShortcutTarget(kind: "control", context: scope, name: "effectPeak.channel." + id, action: "Activate")
            #expect(WaveformShortcutCatalogue.targets.contains(target))
            try #require(controls.contains(target))
            try store.assign(.init(key, .command), to: target)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            try #require(router.handle(event, store: store, keyWindow: window))
        }
        #expect(copied == ["0:05.000", "−1.20 dBFS"])
        #expect(!window.isVisible)
    }

    @Test func peakRankingIsAvailableWithoutOpeningAContextMenu() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let samples = (0..<8_000).map { Float(sin(Double($0) * 0.17 + sin(Double($0) * 0.29)) * 0.85) }
        let clip = try AudioClip(samples: [samples, samples.map { $0 * 0.8 }], sampleRate: 8_000)
        let session = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech, defaults: defaults)
        defer { session.close() }
        session.select(0..<clip.frameCount)
        let view = EffectEditor(effect: .basic(.normalize), editor: session, named: nil, dismiss: {})
        let root = view.defaultAppStorage(defaults).transaction { $0.disablesAnimations = true; $0.animation = nil }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(root))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scope = WaveEffect.normalize.rawValue
        window.title = scope
        let router = InterfaceShortcuts()
        func action(_ name: String) -> InterfaceShortcuts.Action? {
            window.contentView?.layoutSubtreeIfNeeded()
            let target = ShortcutTarget(kind: "control", context: scope, name: name, action: "Activate")
            return router.controls(in: window).first { $0.target == target }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while action("effectPeak.channels") == nil && ContinuousClock.now < deadline { await Task.yield() }
        let disclosure = try #require(action("effectPeak.channels"))
        try #require(disclosure.perform())
        await Task.yield()
        try #require(action("effectPeak.channel.0.copyMaximum")?.enabled == true)
        try #require(action("effectPeak.channel.1.copyTime")?.enabled == true)
        for (width, appearance) in [(520, NSAppearance.Name.aqua), (710, .darkAqua)] {
            window.setContentSize(.init(width: width, height: 472))
            window.contentView?.layoutSubtreeIfNeeded()
            try captureQualityWindow(window, name: "peak-ranking-\(width)", appearance: appearance)
        }
        #expect(!window.isVisible)
    }
}
