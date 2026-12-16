import AppKit
import AVFAudio
import Testing
@testable import AUdit

@MainActor struct ListeningModeTests {
    @Test(arguments: PlaybackChannelMode.allCases)
    func stereoListeningModeRoutesOnlyTheAuditionBuffer(_ mode: PlaybackChannelMode) throws {
        let samples: [[Float]] = [[0.5, -1, 0.25], [0.25, 1, -0.75]]
        let clip = try AudioClip(samples: samples, sampleRate: 48_000)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AudioTransport.buffer(clip: clip, range: 0..<3, reverse: false, format: format))
        mode.apply(to: buffer)
        let planes = try #require(buffer.floatChannelData)
        let heard = (0..<2).map { Array(UnsafeBufferPointer(start: planes[$0], count: 3)) }
        switch mode {
        case .stereo: #expect(heard == samples)
        case .mono: #expect(heard == [[0.375, 0, -0.25], [0.375, 0, -0.25]])
        case .leftToBoth: #expect(heard == [samples[0], samples[0]])
        case .rightToBoth: #expect(heard == [samples[1], samples[1]])
        }
        // Build another buffer from the same clip after routing the audition. The route may modify the
        // playback buffer, but the new read must still return the source's stereo samples.
        let original = try #require(AudioTransport.buffer(clip: clip, range: 0..<3, reverse: false, format: format))
        let originalPlanes = try #require(original.floatChannelData)
        #expect((0..<2).map { Array(UnsafeBufferPointer(start: originalPlanes[$0], count: 3)) } == samples)
    }
}

extension ListeningModeTests {
    @Test func resettingListeningRestoresStereoAndSharedLevelsWithoutChangingTheAppMode() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let output = PlaybackOutput(defaults: defaults)
        output.setChannelMode(.leftToBoth)
        output.set(volume: 0.2, balance: 0.4)
        let project = ProjectPreferences(application: defaults, suite: suite)
        let panel = PlaybackInspector(application: defaults, watchesDevices: false)
        panel.select(project, name: "Interview")
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(PlaybackOutputControls(inspector: panel, output: output)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 480, height: 398))
        window.contentView?.layoutSubtreeIfNeeded()
        let control = try #require(InterfaceShortcuts().controls(in: window).first {
            $0.target == ShortcutTarget(kind: "control", context: "Playback Output", name: "playbackOutput.neutral", action: "Activate")
        })
        #expect(EditingSheetShortcuts.targets.contains(control.target))
        #expect(control.perform())
        await Task.yield()
        #expect(panel.mode == .stereo && output.channelMode == .leftToBoth)
        #expect(output.volume == 1 && output.balance == 0)
    }

    @Test func inspectorFollowsTheSelectedProjectAndItsLiveAudioProducer() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = ProjectPreferences(application: defaults, suite: suite)
        let b = ProjectPreferences(application: defaults, suite: suite)
        let first = ListeningModePreferences(defaults: a.defaults)
        let second = ListeningModePreferences(defaults: b.defaults)
        let panel = PlaybackInspector(application: defaults, watchesDevices: false)
        panel.select(a, name: "Interview")
        panel.mode = .mono
        #expect(panel.overridden && first.routing.mode == .mono)
        panel.select(b, name: "Music")
        #expect(!panel.overridden && panel.mode == .stereo)
        panel.mode = .leftToBoth
        #expect(second.routing.mode == .leftToBoth && first.routing.mode == .mono)
        panel.select(a, name: "Interview")
        #expect(panel.mode == .mono && panel.name == "Interview")
        let mac = OutputDevice(id: "mac", device: 1, name: "Speakers", channels: 2, rate: 48000, buffer: 128, latency: nil)
        let usb = OutputDevice(id: "usb", device: 2, name: "Studio", channels: 4, rate: 48000, buffer: 128, latency: nil)
        a.defaults.set("usb", forKey: "playbackDevice")
        a.defaults.set(3, forKey: "playbackPair")
        a.defaults.set(true, forKey: "fallbackToSystemOutput")
        panel.update([mac], system: 1)
        #expect(panel.requested == "Mac fallback · Speakers · Device layout")
        let player = AVAudioPlayerNode()
        PlaybackOutput.shared.attach(player, defaults: a.defaults, route: .init(device: 1))
        defer { PlaybackOutput.shared.detach(player) }
        panel.update([mac, usb], system: 1)
        #expect(panel.requested == "Studio · Channels 3 and 4")
        #expect(panel.connected(PlaybackOutput.shared.activeRoutes(for: a.defaults)) == "Speakers · Device layout")
        #expect(PlaybackOutput.shared.activeRoutes(for: b.defaults).isEmpty)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(PlaybackOutputControls(inspector: panel)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 520, height: 460))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "playback-output", appearance: .aqua)
        let controls = InterfaceShortcuts().controls(in: window)
        let reset = try #require(controls.first { $0.target == ShortcutTarget(kind: "control", context: "Playback Output", name: "playbackOutput.inherit", action: "Activate") })
        #expect(EditingSheetShortcuts.targets.contains(reset.target))
        #expect(reset.perform())
        await Task.yield()
        #expect(!panel.overridden && panel.mode == .stereo && first.routing.mode == .stereo)
        #expect(second.routing.mode == .leftToBoth && defaults.object(forKey: PlaybackChannelMode.key) == nil)
        window.setContentSize(.init(width: 590, height: 430))
        try captureQualityWindow(window, name: "playback-output-dark", appearance: .darkAqua)
    }
}
