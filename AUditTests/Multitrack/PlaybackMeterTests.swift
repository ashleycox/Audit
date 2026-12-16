import AppKit
import AudioToolbox
import AVFAudio
import SwiftUI
import Testing
@testable import AUdit

struct PlaybackMeterTests {
    @Test func metersFollowAudibleTracksBalanceAndMasterGain() async throws {
        let audio = try AudioClip(samples: [[1, 0.5, 0.25, 0.125]], sampleRate: 20)
        let id = UUID()
        let clip = TimelineRegion(asset: id, name: "Impulse", start: 0, source: 0..<audio.frameCount)
        var right = TimelineTrack(name: "Right", regions: [clip])
        // Pan the only audible track all the way right and apply half gain on the master. The track peak
        // should remain at its own level while the left master channel is silent and the right falls by half.
        right.pan = 1
        var mutedClip = clip
        mutedClip.id = UUID()
        var silent = TimelineTrack(name: "Muted", regions: [mutedClip])
        silent.muted = true
        var project = TimelineProject(sampleRate: 20, tracks: [silent, right], assets: [id: audio])
        project.masterGainDB = 20 * log10(0.5)
        let mix = try await TimelinePlaybackSource.prepare(project)
        let reading = try await mix.levels(at: 1)
        #expect(reading.tracks[silent.id] == nil)
        #expect(reading.tracks[right.id] == 0.5)
        #expect(reading.master == [0, 0.25])
        #expect(try await mix.levels(at: audio.frameCount).master == [0, 0])
    }

    @Test func playbackCanStartAtTheLastFramesOfASparseDay() async throws {
        let frame = 24 * 3600 * 48_000
        let audio = try AudioClip(samples: [[0.25, -0.75, 0.5]], sampleRate: 48_000)
        let id = UUID()
        let track = TimelineTrack(name: "Late clip", regions: [.init(asset: id, name: "Click", start: frame, source: 0..<3)])
        let project = TimelineProject(tracks: [track], assets: [id: audio])
        let source = try await TimelinePlaybackSource.prepare(project)
        #expect(source.master == nil && source.frozen.isEmpty)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 5))
        block.frameLength = 5
        #expect(try source.fill(block, within: (frame - 2)..<(frame + 3)))
        let channels = try #require(block.floatChannelData)
        #expect(Array(UnsafeBufferPointer(start: channels[0], count: 5)) == [0, 0, 0.25, -0.75, 0.5])
        #expect(source.cachedLevels(at: frame).master == [0.75, 0.75])
    }

    @MainActor @Test func renamingATrackKeepsPlaybackDataButChangingGainInvalidatesIt() async throws {
        let audio = try AudioClip(samples: [[1]], sampleRate: 20), id = UUID()
        let track = TimelineTrack(name: "First", regions: [.init(asset: id, name: "Note", start: 0, source: 0..<1)])
        let project = TimelineProject(sampleRate: 20, tracks: [track], assets: [id: audio])
        let session = TimelineSession()
        session.load(project)
        let source = try await TimelinePlaybackSource.prepare(project)
        session.cachedPlayback = source
        session.updateTrack(track.id, action: "Rename Track") { $0.name = "Lead" }
        #expect(session.cachedPlayback === source)
        session.updateTrack(track.id, action: "Track Gain") { $0.gainDB = -6 }
        #expect(session.cachedPlayback == nil)
    }

    @Test func anEditInAnotherRegionRetainsOnlyUnchangedCachedBlocks() async throws {
        let audio = try AudioClip(samples: [[1, 0.5, 0.25, 0.1]], sampleRate: 20), id = UUID()
        let left = TimelineRegion(asset: id, name: "First", start: 0, source: 0..<2)
        let right = TimelineRegion(asset: id, name: "Second", start: 2, source: 2..<4)
        let track = TimelineTrack(name: "Notes", regions: [left, right])
        var project = TimelineProject(sampleRate: 20, tracks: [track], assets: [id: audio])
        let original = try await TimelinePlaybackSource.prepare(project)
        _ = try await original.levels(at: 0)
        _ = try await original.levels(at: 2)
        project.tracks[0].regions[1].start = 3
        let updated = try await TimelinePlaybackSource.prepare(project, recent: original.recentAudio())
        #expect(updated.cachedLevels(at: 0).master == [1, 1])
        #expect(updated.cachedLevels(at: 2).master == [0, 0])
        #expect(try await updated.levels(at: 3).master == [0.25, 0.25])
    }

    @Test(arguments: [false, true])
    func progressiveNativeInsertAndDepthMatchTheRenderedMixIncludingTail(onMaster: Bool) async throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let impulse: [Float] = [0.8] + [Float](repeating: 0, count: 199)
        let audio = try AudioClip(samples: [impulse, impulse.map { $0 * -0.5 }], sampleRate: 48_000), id = UUID()
        let region = TimelineRegion(asset: id, name: "Impulse", start: 0, source: 0..<200)
        let delay = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                     subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        let insert = PluginInsert(descriptor: delay, channelTarget: onMaster ? nil : .right, parameters: [
            String(kDelayParam_DelayTime): 0.006, String(kDelayParam_Feedback): 30, String(kDelayParam_WetDryMix): 65
        ])
        var track = TimelineTrack(name: "Delayed", regions: [region], gainDB: -3, pan: -0.25, format: .stereo)
        track.depth = 0.5
        if !onMaster { track.inserts = [insert] }
        var project = TimelineProject(tracks: [track], assets: [id: audio])
        if onMaster { project.masterInserts = [insert] }
        let expected = try await frozenReference(project)
        let source = try #require(try await TimelineForwardPlayback.prepare(project))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 257))
        var output: [[Float]] = [[], []]
        while output[0].count < expected.frameCount + 515 {
            let start = output[0].count
            block.frameLength = block.frameCapacity
            #expect(try source.fill(block, within: start..<(start + 257)))
            let n = Int(block.frameLength)
            let data = try #require(block.floatChannelData)
            for side in 0..<2 { output[side] += UnsafeBufferPointer(start: data[side], count: n) }
            if n < 257 { break }
        }
        #expect(output[0].count == expected.frameCount)
        for side in 0..<2 {
            let reference = expected.samples(channel: side, in: 0..<expected.frameCount)
            let error = zip(reference, output[side]).map { abs($0 - $1) }.max() ?? 1
            #expect(error < 0.00001)
        }
    }

    @Test func forwardSeekReconstructsNativeEffectStateAcrossSeveralInputBlocks() async throws {
        let rate = 48_000.0, frames = 18_000
        let signal = (0..<frames).map { Float(0.4 * sin(Double($0) * 0.03)) }
        let audio = try AudioClip(samples: [signal], sampleRate: rate), id = UUID()
        let region = TimelineRegion(asset: id, name: "Tone", start: 0, source: 0..<frames)
        let delay = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                     subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        var track = TimelineTrack(name: "Tone", regions: [region])
        track.inserts = [PluginInsert(descriptor: delay, parameters: [
            String(kDelayParam_DelayTime): 0.01, String(kDelayParam_Feedback): 35, String(kDelayParam_WetDryMix): 80
        ])]
        let project = TimelineProject(sampleRate: rate, tracks: [track], assets: [id: audio])
        let expected = try await frozenReference(project)
        let source = try #require(try await TimelineForwardPlayback.prepare(project))
        let range = 9_500..<14_000
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(range.count)))
        block.frameLength = block.frameCapacity
        #expect(try source.fill(block, within: range))
        #expect(block.frameLength == range.count)
        let data = try #require(block.floatChannelData)
        for side in 0..<2 {
            let reference = expected.samples(channel: side, in: range)
            let worst = reference.indices.max { abs(reference[$0] - data[side][$0]) < abs(reference[$1] - data[side][$1]) } ?? 0
            let error = abs(reference[worst] - data[side][worst])
            #expect(error < 0.00001, "Frame \(range.lowerBound + worst): expected \(reference[worst]), got \(data[side][worst]).")
        }
    }
    private func frozenReference(_ project: TimelineProject) async throws -> AudioClip {
        let source = try await TimelinePlaybackSource.prepare(project)
        return try AudioClip.make(frames: source.frameCount, sampleRate: project.sampleRate, channels: 2) { range in
            try source.planes(within: range, metering: false).audio
        }
    }

}

extension PlaybackMeterTests {
    @Test func intersampleOverloadMatchesOfflineTruePeakAcrossMeterBlocks() async throws {
        let wave: [Float] = (0..<9_600).map { $0 % 4 < 2 ? 0.85 : -0.85 }
        let clip = try AudioClip(samples: [wave], sampleRate: 48_000)
        var profile = MeterProfile()
        let range = profile.measuredRange(at: 4_799, count: wave.count, rate: clip.sampleRate)
        let samples = await ChannelLevels.measure(clip, channels: [0], range: range)
        profile.style = .truePeak
        let readings = await ChannelLevels.measure(clip, channels: [0], range: range, profile: profile)
        let reference = try TruePeakAnalysis.measure(clip, range: range)[0]
        #expect(samples[0].value < 1 && readings[0].value > 1)
        #expect(abs(Double(readings[0].value) - reference.amplitude) < 0.000001)
        #expect(profile.label(readings[0].value).hasSuffix("dBTP"))
    }

    @Test func momentaryReadingAgreesWithFourUngatedHops() async throws {
        let tone = (0..<19_200).map { Float(sin(2 * Double.pi * 1_000 * Double($0) / 48_000)) * 0.1 }
        let clip = try AudioClip(samples: [tone], sampleRate: 48_000)
        var profile = MeterProfile()
        profile.style = .momentary
        let range = profile.measuredRange(at: 19_199, count: tone.count, rate: clip.sampleRate)
        let values = await ChannelLevels.measure(clip, channels: [0], range: range, profile: profile)
        let offline = try LevelAnalysis.measure(clip, loudness: true)
        let reference = try #require(offline.level)
        #expect(abs(20 * log10(Double(values[0].value)) - reference) < 0.01)
        #expect(profile.label(values[0].value).hasSuffix("LUFS"))
    }
}

extension PlaybackMeterTests {
    @Test func separateMeterProfilesMeasureTheSameUnchangedMix() async throws {
        let wave: [Float] = (0..<9_600).map { $0 % 4 < 2 ? 0.85 : -0.85 }
        let audio = try AudioClip(samples: [wave], sampleRate: 48_000)
        let id = UUID()
        let track = TimelineTrack(name: "Interview", regions: [.init(asset: id, name: "Speech", start: 0, source: wave.indices)])
        let project = TimelineProject(tracks: [track], assets: [id: audio])
        var profiles = TimelineMeterProfiles()
        profiles.master.style = .truePeak
        profiles.track.style = .rms
        profiles.track.averageMS = 300
        let measured = try await TimelinePlaybackSource.prepare(project, profiles: profiles)
        let levels = try await measured.levels(at: 3_000)
        #expect(levels.masterOverloads == [0, 1] && levels.trackOverloads.isEmpty)
        #expect(abs((levels.tracks[track.id] ?? 0) - 0.85) < 0.0001)
        let original = try await TimelinePlaybackSource.prepare(project)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_000))
        buffer.frameLength = 4_000
        #expect(try measured.fill(buffer, within: 1_200..<5_200))
        let left = try #require(buffer.floatChannelData?[0])
        let output = Array(UnsafeBufferPointer(start: left, count: 4_000))
        #expect(try original.fill(buffer, within: 1_200..<5_200))
        #expect(output == Array(UnsafeBufferPointer(start: left, count: 4_000)))
    }

    @Test func inputTapReadsBothChannelsAndNeverChangesRecordingSamples() {
        var profile = MeterProfile()
        profile.style = .truePeak
        let tap = InputMeterTap(channels: 2, rate: 48_000, profile: profile)
        let pipe = MonitorPipe(track: UUID(), first: 1, count: 2, monitored: false, meter: tap)
        let packed: [Float] = (0..<2400).flatMap { [Float(0), 0.25, $0 % 4 < 2 ? 0.85 : -0.85] }
        pipe.receive(packed, frames: 2400, inputChannels: 3)
        var readings = RecordingReadings(profile: profile)
        readings.measure([pipe], peaks: [pipe.track: 0.85])
        #expect(readings.overloads == [pipe.track])
        #expect(readings.loudest > 1 && packed[2] == 0.85)
        #expect(tap.read() == 0)
    }

    @Test func meterResetDoesNotClearUnrelatedChannelsOrSignals() {
        let id = UUID()
        var hold = TimelinePlaybackPeakHold()
        var profiles = TimelineMeterProfiles()
        profiles.master.clipReset = .manual
        profiles.master.resetWhenStopped = true
        profiles.track.holdSeconds = 1
        hold.update(.init(tracks: [id: 0.5], master: [1.1, 0.9], masterOverloads: [0]), at: 0, profiles: profiles)
        hold.reset(channel: 1)
        #expect(hold.master[1] == nil && hold.master[0]?.clipped == true)
        #expect(hold.tracks[id]?.peak == 0.5)
        hold.stop()
        #expect(hold.master[0]?.peak == nil && hold.master[0]?.clipped == true)
        hold.update(.init(tracks: [id: 0.2]), at: 1.1, profiles: profiles)
        #expect(hold.tracks[id]?.peak == 0.2)
        hold.reset(track: id)
        #expect(hold.tracks[id] == nil && hold.master[0]?.clipped == true)
    }
}

/// Read the same public accessibility elements used by the shortcut router.
/// Keep the panel offscreen and send events only to this isolated window.
@MainActor struct MixerInterfaceTests {
    private let suite: String
    private let defaults: UserDefaults
    private let session: TimelineSession
    private let window: NSWindow

    init() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        // Opening Recording Setup from a strip must not query a real
        // microphone or enumerate storage on the test machine.
        let inventory = RecordingPathInventory(inputs: [.init(id: .system, name: "Mac audio", channels: 2, rate: 48_000)],
                                               outputs: [], system: 0, destination: URL(filePath: "/Recorded Takes"),
                                               bytes: 4_608_000_000)
        let session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: SilentTimelinePlayback(), recordingInventory: inventory)
        let view = MixerView(session: session).defaultAppStorage(defaults)
        window = NSWindow(contentViewController: ShortcutSurface.hosting(view, sizing: []))
        window.identifier = .init("AUdit.Surface.Mixer")
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 988, height: 394))
        self.suite = domain
        self.defaults = defaults
        self.session = session
    }

    private func close() {
        window.close()
        session.close()
        defaults.removePersistentDomain(forName: suite)
    }

    private func children(_ root: AnyObject) -> [AnyObject] {
        AUditControlChildren(root).map { $0 as AnyObject }
    }

    private func element(_ id: String, in root: AnyObject? = nil, attribute: String = "AXIdentifier") throws -> AnyObject {
        window.contentView?.layoutSubtreeIfNeeded()
        var visited = [ObjectIdentifier: AnyObject]()
        var queue = [root ?? window]
        while let item = queue.popLast() {
            let key = ObjectIdentifier(item)
            guard visited[key] == nil else { continue }
            visited[key] = item
            if AUditControlString(item, attribute) == id { return item }
            queue += children(item)
        }
        throw ToolFailure.problem("Missing mixer element \(id).")
    }

    private func label(_ element: AnyObject) -> String { AUditControlString(element, "AXDescription") }
    private func role(_ element: AnyObject) -> String { AUditControlString(element, "AXRole") }

    private func reading(_ element: AnyObject) -> String {
        guard let object = element as? NSObject else { return "" }
        for selector in [#selector(NSAccessibilityProtocol.accessibilityValueDescription),
                         #selector(NSAccessibilityProtocol.accessibilityValue)] where object.responds(to: selector) {
            if let text = object.perform(selector)?.takeUnretainedValue() as? String, !text.isEmpty { return text }
        }
        return AUditControlString(element, "AXValue")
    }

    private func action(_ id: String, _ command: String) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let target = ShortcutTarget(kind: "control", context: MixerPanel.title, name: id, action: command)
        let controls = InterfaceShortcuts().controls(in: window)
        return try #require(controls.first { $0.target == target })
    }

    @Test func sharedMeterReportsOneReadingIncludingOverloadWithoutRepeatingItsCaption() async throws {
        defer { close() }
        let meter = EditorPeakMeter(name: "Source channel 1", shortName: "S1", current: 1.1, held: 1.2, showsNumber: true)
            .defaultAppStorage(defaults)
        window.contentViewController = ShortcutSurface.hosting(meter, sizing: [])
        await Task.yield()
        let readingNode = try element("Source channel 1", attribute: "AXDescription")
        #expect(role(readingNode) == "AXStaticText")
        #expect(children(readingNode).isEmpty)
        #expect(AUditControlString(readingNode, "AXHelp").isEmpty)
        let value = reading(readingNode)
        #expect(value.contains("Sample peak") && value.contains("dBFS"))
        #expect(value.contains("hold") && value.contains("clipping now"))
    }

    @Test func recordingOverviewReportsOnlyHoldsStillInTheCaptureHistory() async throws {
        defer { close() }
        let first = UUID(), second = UUID()
        var meters = RecordingMeters()
        func value(compact: Bool = false) async throws -> String {
            let view = RecordingInputPeakView(peak: 0, meters: meters, compact: compact).defaultAppStorage(defaults)
            window.contentViewController = ShortcutSurface.hosting(view, sizing: [])
            await Task.yield()
            let level = try element("Recording level", attribute: "AXDescription")
            return reading(level)
        }
        #expect(try await value().hasSuffix("no hold"))
        meters.update(.init(values: [first: 0.5, second: 0]), at: 0)
        let profile = meters.current.profile
        #expect(try await value().hasSuffix("hold " + profile.label(0.5)))

        // The live reading still includes the first input. Its reset
        // must expose the other input's silent hold, not the old peak.
        meters.reset(track: first)
        #expect(try await value(compact: true).hasSuffix("hold " + profile.label(0)))
        meters.reset(track: second)
        let cleared = try await value()
        #expect(cleared.contains(profile.label(0.5)) && cleared.hasSuffix("no hold"))
        #expect(!window.isVisible)
    }

    @Test func stoppingClearsThePeakWithoutClearingAManualOverload() async throws {
        defer { close() }
        let track = TimelineTrack(name: "Voice")
        session.load(.init(tracks: [track]))
        var profiles = TimelineMeterProfiles()
        profiles.master.resetWhenStopped = true
        profiles.master.clipReset = .manual
        profiles.track = profiles.master
        session.playbackPeakHold.update(.init(tracks: [track.id: 1.2], master: [1.2, 0],
                                              trackOverloads: [track.id], masterOverloads: [0]), at: 0, profiles: profiles)
        session.playbackPeakHold.stop()
        await Task.yield()
        #expect(session.playbackPeakHold.master[1] == nil)
        for name in ["Master left", "Voice · After track gain"] {
            let meter = try element(name)
            #expect(reading(meter).hasSuffix("no hold, held overload"))
        }
        let reset = try action("Master left", "Reset Channel Hold")
        #expect(reset.enabled)
        try captureQualityWindow(window, name: "mixer-overload-after-stop", appearance: .aqua)
        try captureQualityWindow(window, name: "mixer-overload-after-stop-dark", appearance: .darkAqua)

        // A subsequent silent measurement is a real peak. It must leave
        // the independent overload indication in place until reset.
        session.playbackPeakHold.update(.init(master: [0, 0]), at: 1, profiles: profiles)
        await Task.yield()
        #expect(try reading(element("Master left")).hasSuffix("hold −∞ dBFS, held overload"))
        try #require(try action("Master left", "Reset Channel Hold").perform())
        await Task.yield()
        #expect(try reading(element("Master left")).hasSuffix("no hold"))
        #expect(session.playbackPeakHold.tracks[track.id]?.clipped == true && !window.isVisible)
    }

    @Test func clearingASilentMasterHoldIsAudibleInTheEditorAndMixer() async throws {
        defer { close() }
        // A measured block of zeroes and an absent hold have identical
        // bar lengths. Inspect the two independent, user-facing AX values.
        session.load(.init(tracks: [TimelineTrack(name: "Voice")]))
        session.playbackPeakHold.update(.init(master: [0, 0.5]), at: 0, profiles: .init())
        let meter = TimelineMasterMeter(session: session, channel: 0).defaultAppStorage(defaults)
        let editor = NSWindow(contentViewController: ShortcutSurface.hosting(meter, sizing: []))
        editor.isReleasedWhenClosed = false
        editor.setContentSize(.init(width: 220, height: 40))
        defer { editor.close() }

        func readings() throws -> [String] {
            editor.contentView?.layoutSubtreeIfNeeded()
            return try [reading(element("Master left", in: editor)), reading(element("Master left"))]
        }
        await Task.yield()
        let silent = try readings()
        #expect(silent[0] == silent[1] && silent[0].contains("hold −∞ dBFS"))
        let reset = try element("meter.reset.master.0", in: editor)
        try #require(AUditActivateControl(reset, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        let cleared = try readings()
        #expect(cleared[0] == cleared[1] && cleared[0].hasSuffix("no hold"))
        #expect(session.playbackPeakHold.master[1]?.peak == 0.5)
        #expect(!editor.isVisible && !window.isVisible)
    }

    @Test func mixerNavigatesWholeStripsInsteadOfRowsOfUnrelatedControls() async throws {
        defer { close() }
        // Equal names verify that order, routing, focus and shortcuts are
        // attached to a particular track rather than its editable title.
        let bus = TimelineTrack(name: "Bus")
        let second = TimelineTrack(name: "Dialogue", locked: true)
        var first = TimelineTrack(name: "Dialogue")
        first.automation = TrackAutomation(sends: [bus.id: -12])
        session.load(.init(tracks: [first, second, bus]))
        await Task.yield()
        let navigation = try element("mixer.group.navigation")
        #expect(role(navigation) == "AXGroup")
        #expect(label(navigation) == "Mixer navigation")
        let area = try element("Tracks", attribute: "AXDescription")
        let strips = children(area).filter { role($0) != "AXScrollBar" }
        #expect(strips.map(label) == ["Track 1, Dialogue", "Track 2, Dialogue", "Track 3, Bus"])
        let prefix = "mixer.group." + first.id.uuidString
        let channel = try element(prefix)
        let sibling = try element("mixer.group." + second.id.uuidString)
        let master = try element("mixer.group.master")
        #expect(role(channel) == "AXGroup")
        #expect(label(channel) == "Track 1, Dialogue")
        #expect(label(sibling) == "Track 2, Dialogue")
        #expect(label(master) == "Master")
        #expect(reading(channel) == "Gain 0 decibels. Pan centre")
        #expect(reading(sibling).contains("Locked"))
        let controls = try element(prefix + ".controls", in: channel)
        #expect(children(controls).map(label) == ["Mute Track 1", "Solo Track 1", "Set Up Input for Track 1"])
        #expect(children(controls).map(role) == ["AXCheckBox", "AXCheckBox", "AXButton"])
        #expect(children(channel).filter { role($0) == "AXTextField" }.map(label) == ["Pan (%) for Track 1", "Gain (dB) for Track 1"])
        #expect(!children(channel).contains { role($0) == "AXSlider" })
        let level = try element("strip.gain", in: channel)
        #expect(label(level).contains("Gain"))
        #expect(children(channel).filter { role($0) == "AXStaticText" }.map(label) == ["After track gain"])
        #expect(!children(master).contains { role($0) == "AXStaticText" })
        let locked = try element("strip.\(second.id).gain", in: sibling)
        #expect(!AUditControlEnabled(locked))
        let selected = try element("strip.\(second.id).select", in: sibling)
        let responder = window.firstResponder
        #expect(AUditActivateControl(selected, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        #expect(window.firstResponder === responder)
        #expect(session.selectedTracks == [first.id])
        let next = try element("mixer.group." + second.id.uuidString)
        #expect(try !AUditControlEnabled(element("strip.gain", in: next)))
    }

    @Test func browsingHiddenTracksLeavesTheTimelineIntactUntilExplicitSelection() async throws {
        defer { close() }
        let input = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        let folder = TrackFolder(name: "Session")
        let audio = try AudioClip(samples: [[0.25, -0.25, 0.5, -0.5]], sampleRate: 48_000)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Phrase", start: 0, source: 0..<4)
        let first = TimelineTrack(name: "Piano", regions: [region])
        var hidden = TimelineTrack(name: "Room", folderID: folder.id)
        hidden.input = input
        let other = TimelineTrack(name: "Voice")
        var project = TimelineProject(sampleRate: 48_000, tracks: [first, hidden, other], assets: [asset: audio])
        project.folders = [folder]
        session.load(project)
        session.selectedTracks = [first.id, other.id]
        session.setTrackCommandTarget(first.id)
        session.trackSelectionAnchor = first.id
        session.selectedRegion = region.id
        session.selection = 1..<3
        session.collapsedFolders = [folder.id]
        await Task.yield()
        let stale = try action("strip.gain.slider", "Increase")
        for id in ["mixer.next", "strip.solo", "strip.arm", "strip.mute"] {
            let operation = try action(id, "Activate")
            try #require(operation.enabled && operation.perform())
            await Task.yield()
            #expect(session.selectedTracks == [first.id, other.id])
            #expect(session.selectedRegion == region.id)
            #expect(session.selection == 1..<3)
            #expect(session.collapsedFolders == [folder.id])
            #expect(session.keyboardFocusTrack == first.id)
            #expect(session.trackSelectionAnchor == first.id)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(!stale.perform())
        #expect(session.project.tracks.map(\.gainDB) == [0, 0, 0])
        let room = session.project.tracks[1]
        #expect(room.solo && room.armed && room.muted)
        #expect(!session.project.tracks[0].solo && !session.project.tracks[2].muted)
        let select = try action("mixer.selectInTimeline", "Activate")
        try #require(select.enabled && select.perform())
        #expect(session.selectedTracks == [room.id])
        #expect(session.selectedRegion == nil)
        #expect(session.selection == 1..<3)
        #expect(session.collapsedFolders.isEmpty)
        #expect(session.keyboardFocusTrack == room.id)
    }

    /// SwiftUI publishes the scroll position and the next group of live
    /// faders in separate transactions. Wait for the specific field to
    /// enter the visible area before testing a shortcut or drawing the view.
    private func waitForVisibleField(_ id: String) async throws {
        let content = try #require(window.contentView)
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            await withCheckedContinuation { continuation in
                RunLoop.main.perform { continuation.resume() }
            }
            content.layoutSubtreeIfNeeded()
            let bounds = window.convertToScreen(content.convert(content.bounds, to: nil))
            if let item = try? element(id) {
                let frame = AUditControlFrame(item)
                if !frame.isEmpty, bounds.contains(frame) { return }
            }
        } while ContinuousClock.now < deadline
        throw ToolFailure.problem("Missing visible mixer field \(id) at \(content.bounds.size).")
    }

    @Test func distantMixerHeadersKeepTheirOrderAndActivateTheCorrectControls() async throws {
        defer { close() }
        let tracks = (1...40).map { TimelineTrack(name: "Track \($0)") }
        session.load(.init(tracks: tracks))
        window.setContentSize(MixerPanel.minimumSize)
        await Task.yield()
        let area = try element("Tracks", attribute: "AXDescription")
        let groups = children(area).filter { role($0) == "AXGroup" }
        #expect(groups.map(label) == tracks.map(\.name))
        let last = try #require(groups.last)
        // A distant track still has a discoverable focus button. Its
        // faders and meters should only appear when brought into use.
        #expect(children(last).map(role) == ["AXButton"])
        let reveal = try element("strip.\(tracks[39].id).select", in: last)
        try #require(AUditActivateControl(reveal, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        let mute = try action("strip.mute", "Activate")
        try #require(mute.enabled && mute.perform())
        #expect(session.project.tracks.filter(\.muted).map(\.id) == [tracks[39].id])
        #expect(session.selectedTracks == [tracks[0].id])

        // A wider viewport must mount the neighbouring faders too.
        for (name, size, appearance) in [("minimum", MixerPanel.minimumSize, NSAppearance.Name.aqua),
                                         ("wide", NSSize(width: 1400, height: 620), .darkAqua)] {
            window.setContentSize(size)
            try await waitForVisibleField(name == "minimum" ? "strip.gain" : "strip.\(tracks[34].id).gain")
            try captureQualityWindow(window, name: "mixer-last-" + name, appearance: appearance)
        }
        let gain = try action("strip.gain.slider", "Decrease")
        try #require(gain.enabled && gain.perform())
        #expect(session.project.tracks[39].gainDB == -0.1)
        #expect(session.project.tracks[0].gainDB == 0)
    }

    @Test func scrollingAnUncommittedGainOutOfViewPreservesItsOriginalTarget() async throws {
        defer { close() }
        let first = TimelineTrack(name: "Piano")
        let last = TimelineTrack(name: "Strings")
        let middle = (1...14).map { TimelineTrack(name: "Channel \($0)") }
        window.setContentSize(MixerPanel.minimumSize)
        session.load(.init(tracks: [first] + middle + [last]))
        await Task.yield()
        try #require(try action("strip.gain", "Focus").perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.enabledTextCheckingTypes = 0
        field.selectAll(nil)
        field.insertText("-4", replacementRange: field.selectedRange())
        // The local scroll action leaves the text field in use. Return
        // must still edit the original track, even after changing targets.
        await Task.yield()
        let reveal = try element("strip.\(last.id).select")
        try #require(AUditActivateControl(reveal, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        try await waitForVisibleField("strip.gain")
        let lastGroup = try element("mixer.group." + last.id.uuidString)
        _ = try element("strip.gain", in: lastGroup)
        #expect(window.firstResponder === field)
        // SwiftUI reconfigures the AppKit editor when the strip's shortcut
        // target changes. This Return must stay local to the numeric field.
        field.enabledTextCheckingTypes = 0
        field.insertNewline(nil)
        await Task.yield()
        #expect(session.project.tracks.first?.gainDB == -4)
        #expect(session.project.tracks.last?.gainDB == 0)
    }

    @Test func updatingMixerLevelsLeavesTheEditingFieldAndStripDescriptionAlone() async throws {
        defer { close() }
        let track = TimelineTrack(name: "Music", gainDB: -5, pan: 0.3)
        session.load(.init(tracks: [track]))
        await Task.yield()
        let id = "mixer.group." + track.id.uuidString
        let original = try reading(element(id))
        let panel = InterfaceShortcuts()
        let target = ShortcutTarget(kind: "control", context: MixerPanel.title, name: "strip.gain", action: "Focus")
        let store = ShortcutStore(defaults: defaults)
        let chord = ShortcutChord("j", [.command, .shift, .option])
        try store.assign(chord, to: target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "J",
            charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38))
        try #require(panel.handle(event, store: store, keyWindow: window))
        let field = try #require(window.firstResponder as? NSTextView)
        session.trackLevels = [track.id: 0.5]
        session.masterLevels = [0.5, 0.25]
        session.playbackPeakHold.update(.init(tracks: session.trackLevels, master: session.masterLevels), at: 0, profiles: .init())
        await Task.yield()
        #expect(try reading(element(id)) == original)
        #expect(window.firstResponder === field)
        let level = try element("Music · After track gain")
        #expect(label(level) == "After track gain")
        #expect(reading(level).contains("hold"))
        let master = try element("mixer.group.master.meters")
        #expect(children(master).filter { role($0) == "AXStaticText" }.map(label) == ["Left", "Right"])
        #expect(original.contains("Gain -5 decibels"))
        #expect(original.contains("Pan 30% right"))
        // The offscreen editor accepts a literal number. Keep the system
        // spell checker and data detectors out of this local Return event.
        field.enabledTextCheckingTypes = 0
        field.selectAll(nil)
        field.insertText("-9", replacementRange: field.selectedRange())
        field.insertNewline(nil)
        await Task.yield()
        #expect(session.selectedTrack?.gainDB == -9)
        #expect(session.project.masterGainDB == 0)
    }

    @Test func fadersRespectTenthsAndTheInputCheckLock() async throws {
        defer { close() }
        let track = TimelineTrack(name: "Keys")
        session.load(.init(tracks: [track]))
        await Task.yield()
        let pan = try action("strip.pan.slider", "Increase")
        try #require(pan.enabled && pan.perform())
        await Task.yield()
        let gain = try action("strip.gain.slider", "Decrease")
        try #require(gain.enabled && gain.perform())
        await Task.yield()
        #expect(session.selectedTrack?.pan == 0.001)
        #expect(session.selectedTrack?.gainDB == -0.1)
        session.checkingInputs = true
        await Task.yield()
        #expect(try !action("strip.gain.slider", "Decrease").enabled)
        #expect(try !action("master.gain.slider", "Increase").enabled)
        #expect(try label(element("Keys · Input")) == "Input")
    }

    @Test func shortcutsAssignedToTheFormerMeterNamesStillClearJustThoseHolds() async throws {
        defer { close() }
        let track = TimelineTrack(name: "Piano")
        session.load(.init(tracks: [track]))
        session.playbackPeakHold.update(.init(tracks: [track.id: 0.8], master: [0.8, 0.6]), at: 0, profiles: .init())
        await Task.yield()
        let reset = try action("Piano · After track gain", "Reset Track Hold")
        try #require(reset.enabled && reset.perform())
        await Task.yield()
        #expect(session.playbackPeakHold.tracks[track.id] == nil)
        #expect(session.playbackPeakHold.master.count == 2)
        let left = try action("Master left", "Reset Channel Hold")
        try #require(left.enabled && left.perform())
        await Task.yield()
        #expect(session.playbackPeakHold.master[0] == nil)
        #expect(session.playbackPeakHold.master[1]?.peak == 0.6)
    }

    @Test func longNamesAndOverloadsFitTheCompactAndWideMixer() async throws {
        defer { close() }
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        defaults.set(true, forKey: EditorDisplay.Key.numericMeters)
        let bus = TimelineTrack(name: "Room")
        var track = TimelineTrack(name: "Interview over the closing credits and final music cue")
        track.inserts = [.init(descriptor: .init(name: "High-pass Filter", manufacturer: "Apple",
            type: kAudioUnitType_Effect, subtype: kAudioUnitSubType_HighPassFilter, vendor: kAudioUnitManufacturer_Apple), bypassed: true)]
        track.automation = .init(sends: [bus.id: -6])
        session.load(.init(tracks: [track, bus, TimelineTrack(name: "Music"), TimelineTrack(name: "Ambience")]))
        session.trackLevels = [track.id: 1.1]
        session.masterLevels = [1.1, 0.7]
        let readings = TimelineMeterLevels(tracks: session.trackLevels, master: session.masterLevels,
                                           trackOverloads: [track.id], masterOverloads: [0])
        session.playbackPeakHold.update(readings, at: 0, profiles: .init())
        await Task.yield()
        // Open the display disclosure with a saved width shortcut.
        for _ in 0..<3 {
            let width = try action("mixer.width", "Decrease")
            try #require(width.enabled && width.perform())
            await ShortcutDisclosure.pending(in: window)?.value
            await Task.yield()
        }
        #expect(try reading(element("mixer.width")) == "144 points")
        let expand = try action("strip.details", "Activate")
        try #require(expand.enabled && expand.perform())
        await Task.yield()
        for (style, size, appearance) in [("compact", MixerPanel.minimumSize, NSAppearance.Name.aqua),
                                          ("standard", NSSize(width: 910, height: 390), .darkAqua),
                                          ("details", NSSize(width: 778, height: 650), .darkAqua),
                                          ("wide", NSSize(width: 1380, height: 650), .accessibilityHighContrastDarkAqua)] {
            window.setContentSize(size)
            await Task.yield()
            let first = try element("mixer.group." + track.id.uuidString)
            #expect(label(first).contains(track.name))
            #expect(try reading(element("strip.inserts", in: first)).contains("High-pass Filter (bypassed)"))
            #expect(try label(element("mixer.group.master")) == "Master")
            try captureQualityWindow(window, name: "mixer-levels-" + style, appearance: appearance)
        }
    }
}

extension MixerInterfaceTests {
    /// Capture the real setup sheet without presenting a modal window or
    /// allowing it to take the user's keyboard focus.
    @MainActor private final class OffscreenSetupWindow: NSWindow {
        private(set) var setup: NSWindow?
        override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
            setup = sheet
        }
    }

    @Test func inputSetupTargetsTheBrowsedStripWithoutArmingOrSelectingIt() async throws {
        defer { close() }
        let source = TimelineTrack(name: "Host", input: .init(source: .system, firstChannel: 0, channels: 2))
        let guest = TimelineTrack(name: "Guest")
        session.load(.init(tracks: [source, guest]))
        await session.refreshInputs()
        try #require(session.hasRecordingInput(source, available: session.availableInputs))
        let document = TimelineDocument()
        let parent = OffscreenSetupWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        parent.isReleasedWhenClosed = false
        document.addWindowController(NSWindowController(window: parent))
        session.analysisDocument = document
        defer { parent.setup?.close(); document.close() }
        await Task.yield()
        try #require(try action("mixer.next", "Activate").perform())
        await Task.yield()
        #expect(!session.canPerformTrackMenuCommand(.armTracks, trackID: guest.id))
        #expect(!session.performTrackMenuCommand(.armTracks, trackID: guest.id))
        #expect(session.trackDialog == nil && parent.setup == nil)
        let setup = try action("strip.setupInput", "Activate")
        try #require(setup.enabled && setup.perform())
        let sheet = try #require(parent.setup)
        sheet.contentView?.layoutSubtreeIfNeeded()
        let arm = try element("recordSetup.arm", in: sheet)
        // Host has an input, Guest does not. Setup must be on Guest.
        #expect(!AUditControlEnabled(arm))
        #expect(!sheet.isVisible && !parent.isVisible && !window.isVisible)
        #expect(session.selectedTracks == [source.id])
        #expect(!session.project.tracks.contains { $0.armed })
    }

    @Test func inputAndArmControlsFollowDeviceAvailabilityAndRetainTheTrackIdentity() async throws {
        defer { close() }
        let first = TimelineTrack(name: "Track 1", input: .init(source: .device("desk"), firstChannel: 0, channels: 2))
        session.load(.init(tracks: [first]))
        #expect(session.canPerform(.armTracks))
        session.availableInputs = []
        #expect(!session.canPerform(.armTracks))
        session.availableInputs = [.init(id: .device("desk"), name: "Console", channels: 1)]
        await Task.yield()
        #expect(try label(element("mixer.group." + first.id.uuidString)) == "Track 1")
        #expect(try role(element("strip.setupInput")) == "AXButton")
        #expect(TrackStatus(session).rows.first?.input == "Input unavailable")
        #expect(!session.canPerform(.armTracks))
        session.busy = true
        await Task.yield()
        #expect(try !action("strip.setupInput", "Activate").enabled)
        #expect(!session.performTrackMenuCommand(.setupRecording, trackID: first.id))
        session.busy = false
        session.availableInputs = [.init(id: .device("desk"), name: "Console", channels: 2)]
        await Task.yield()
        #expect(try role(element("strip.arm")) == "AXCheckBox")
        #expect(!session.canPerformTrackMenuCommand(.setupRecording, trackID: first.id))
        #expect(session.canPerform(.armTracks))
        try #require(try action("strip.arm", "Activate").perform())
        #expect(session.selectedTrack?.armed == true)
        session.availableInputs = [.init(id: .system, name: "Mac audio", channels: 2)]
        await Task.yield()
        #expect(try role(element("strip.setupInput")) == "AXButton")
        #expect(session.canPerform(.armTracks))
        #expect(session.performTrackMenuCommand(.armTracks, trackID: first.id))
        #expect(session.selectedTrack?.armed == false)
        #expect(!session.canPerform(.armTracks))
        #expect(session.selectedTrack?.input == first.input)
    }

    @Test func minimumMixerSizeExposesGainAndDetailsWithoutVerticalScrolling() async throws {
        defer { close() }
        session.load(.init(tracks: [TimelineTrack(name: "Piano"), TimelineTrack(name: "Strings")]))
        window.setContentSize(MixerPanel.minimumSize)
        await Task.yield()
        for display in [false, true] {
            if display {
                try #require(try action("mixer.display", "Activate").perform())
                await Task.yield()
            }
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            let frame = window.convertToScreen(content.convert(content.bounds, to: nil))
            for id in ["strip.gain", "strip.details", "master.gain", "master.details"] {
                let item = try element(id)
                let bounds = AUditControlFrame(item)
                // Disclosure triangles have extra horizontal hit slop.
                // Check the entire vertical extent, including the label.
                let area = id.hasSuffix(".details") ? frame.insetBy(dx: -4, dy: 0) : frame
                #expect(!bounds.isEmpty && area.contains(bounds), "\(id) \(bounds) in \(area)")
            }
            try captureQualityWindow(window, name: display ? "minimum-mixer-display" : "minimum-mixer", appearance: .aqua)
        }
    }
}

extension MixerInterfaceTests {
    @Test func mixerControlsIdentifyTheirChannelsWithoutTheGroupHeading() async throws {
        defer { close() }
        let guest = TimelineTrack(name: "Guest")
        let master = TimelineTrack(name: "Master")
        let moved = TimelineTrack(name: "Track 3")
        session.load(.init(tracks: [TimelineTrack(name: "Host"), guest, master, moved]))
        await Task.yield()
        // The rotor flattens the tree. A run of identical “Gain” or
        // “Mute” entries cannot tell the editor which track will change.
        for (prefix, channel) in [("strip", "Host"), ("strip.\(guest.id)", "Guest")] {
            for (key, name) in [("select", "Focus strip for"), ("mute", "Mute"), ("solo", "Solo"),
                                ("setupInput", "Set Up Input for"), ("pan", "Pan (%) for"),
                                ("gain", "Gain (dB) for"), ("details", "Details for")] {
                let control = try element(prefix + "." + key)
                #expect(label(control) == name + " " + channel, "\(key) for \(channel)")
            }
        }
        #expect(try label(element("strip.\(master.id).gain")) == "Gain (dB) for Track 3, Master")
        #expect(try label(element("strip.\(moved.id).gain")) == "Gain (dB) for Track 4, Track 3")
        #expect(try label(element("master.gain")) == "Gain (dB) for Master")
        #expect(try label(element("master.details")) == "Details for Master")
    }

    @Test func mixerFieldActionsAdjustPanAndGainInTenthsWithoutSelectingTheTrack() async throws {
        defer { close() }
        let first = TimelineTrack(name: "Voice")
        let keys = TimelineTrack(name: "Keys")
        session.load(.init(tracks: [first, keys]))
        await Task.yield()

        // AppKit exports SwiftUI's adjustable text field actions in the
        // Actions menu. Exercise that surface directly, without going
        // through the keyboard assignment for the companion slider.
        func adjust(_ id: String, _ operation: String) async throws {
            let field = try element(id)
            try #require(role(field) == "AXTextField")
            let action = try #require(AUditControlCustomActions(field).first { $0.name == operation })
            try #require(AUditInvokeCustomAction(action))
            await Task.yield()
        }

        try await adjust("strip.\(keys.id).pan", "increment")
        try await adjust("strip.\(keys.id).gain", "decrement")
        try await adjust("master.gain", "increment")
        #expect(session.project.tracks[1].pan == 0.001)
        #expect(session.project.tracks[1].gainDB == -0.1)
        #expect(session.project.masterGainDB == 0.1)
        #expect(session.project.tracks[0].pan == 0 && session.project.tracks[0].gainDB == 0)
        #expect(session.selectedTracks == [first.id] && !window.isVisible)
    }
}
