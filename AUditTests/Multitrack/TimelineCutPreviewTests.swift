import AppKit
import AVFAudio
import Testing
@testable import AUdit

@MainActor
final class SilentTimelinePlayback: TimelinePlayback {
    var currentFrame = 0
    var eventFrame: Int?
    var isRunning = false
    var interrupted = false
    var interruptionMessage: String?
    private(set) var samples: [[Float]] = []
    private(set) var bounds = 0..<0

    func frame(atHostTime time: UInt64) -> Int { eventFrame ?? currentFrame }
    func stop() { isRunning = false }

    func start(sampleRate: Double, channels: Int, at frame: Int, rate: Double, until boundary: Int,
               sequence: PlaybackSequence?, fill: @escaping @Sendable (AVAudioPCMBuffer, Range<Int>, Int) throws -> Bool) throws {
        currentFrame = frame
        let count = min(abs(boundary - frame), 4096)
        bounds = rate > 0 ? frame..<(frame + count) : (frame - count)..<frame
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: UInt32(channels)))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count)))
        buffer.frameLength = buffer.frameCapacity
        try #require(try fill(buffer, bounds, 0))
        let data = try #require(buffer.floatChannelData)
        samples = (0..<channels).map { Array(UnsafeBufferPointer(start: data[$0], count: Int(buffer.frameLength))) }
        isRunning = true
    }
}

@MainActor struct TimelineCutPreviewTests {
    private let domain = UUID().uuidString
    private let defaults: UserDefaults
    private let player = SilentTimelinePlayback()
    private let session: TimelineSession
    private let undo = UndoManager()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "cutPreviewLinked")
        defaults.set(0.2, forKey: "cutPreviewBefore")
        defaults.set(0.3, forKey: "cutPreviewAfter")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        session = TimelineSession(speech: speech, defaults: defaults, transport: player)
        session.undoManager = undo
    }

    private func close() {
        session.close()
        defaults.removePersistentDomain(forName: domain)
    }

    private func loadMix() throws {
        let voice = try AudioClip(samples: [(0..<15).map { Float($0) / 32 }], sampleRate: 10)
        let music = try AudioClip(samples: [(0..<15).map { Float(15 - $0) / 16 }], sampleRate: 10)
        let voiceID = UUID(), musicID = UUID()
        var dialogue = TimelineTrack(name: "Dialogue", regions: [.init(asset: voiceID, name: "Interview", start: 0, source: 0..<15)])
        var bed = TimelineTrack(name: "Music", regions: [.init(asset: musicID, name: "Bed", start: 0, source: 0..<15)])
        dialogue.pan = -1
        bed.pan = 1
        session.load(TimelineProject(sampleRate: 10, tracks: [dialogue, bed], assets: [voiceID: voice, musicID: music]))
        session.selection = 4..<9
        session.seek(12)
    }

    @Test(arguments: [true, false])
    func spacePausesAtKeypressFrameDuringPlayback(forward: Bool) throws {
        defer { close() }
        try loadMix()
        session.status = forward ? "Playing" : "Rewinding"
        session.playing = true
        player.eventFrame = 8
        // Set the later position on either side of frame eight depending on playback direction. Pausing
        // should use the event's audible frame in both cases.
        player.currentFrame = forward ? 10 : 6
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 480, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let lane = LaneResponder(session: session, track: session.project.tracks[0])
        lane.shortcuts = ShortcutStore(defaults: defaults)
        window.contentView?.addSubview(lane)
        try #require(window.makeFirstResponder(lane))
        let space = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: 49))
        lane.keyDown(with: space)
        #expect(!session.playing && session.status == "Paused" && session.position == 8)
    }

    @Test(arguments: [EditorCommand.play, .stop, .rewind, .fastForward, .markStart, .markFinish, .playBeforePlayhead, .playAfterPlayhead, .playAroundPlayhead])
    func keyboardTransportUsesTheEventFrame(_ command: EditorCommand) async throws {
        defer { close() }
        try loadMix()
        let reversing = command == .play || command == .fastForward
        session.status = reversing ? "Rewinding" : "Playing"
        session.playing = true
        player.isRunning = true
        player.eventFrame = 6
        player.currentFrame = reversing ? 4 : 8
        session.cachedPlayback = try await TimelinePlaybackSource.prepare(session.project)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 480, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let lane = LaneResponder(session: session, track: session.project.tracks[0])
        lane.shortcuts = ShortcutStore(defaults: defaults)
        try lane.shortcuts.assign(.init("b"), to: command)
        window.contentView?.addSubview(lane)
        try #require(window.makeFirstResponder(lane))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        lane.keyDown(with: event)
        switch command {
        case .play, .rewind, .fastForward:
            #expect(session.position == 6)
            await session.playbackRequest?.value
            #expect(player.currentFrame == 6 && player.isRunning)
            #expect((session.speed < 0) == (command == .rewind))
        case .stop: #expect(session.position == 6 && !session.playing && session.status == "Stopped")
        case .markStart: #expect(session.selection == 6..<9 && session.playing)
        case .markFinish: #expect(session.selection == 4..<6 && session.playing)
        case .playBeforePlayhead, .playAfterPlayhead:
            await session.playbackRequest?.value
            #expect(player.isRunning && session.position == 6)
            #expect(player.bounds == (command == .playBeforePlayhead ? 0..<6 : 6..<15))
        case .playAroundPlayhead:
            await session.playbackRequest?.value
            #expect(player.isRunning && player.bounds == 0..<15 && session.position == 6)
        default: Issue.record("Unexpected transport command")
        }
    }

    @Test(arguments: [true, false], [true, false])
    func previewMatchesCommittedCutForScopeAndGapPolicy(ripple: Bool, all: Bool) async throws {
        defer { close() }
        try loadMix()
        defaults.set(ripple, forKey: "closeGapAfterDelete")
        let focused = session.keyboardFocusTrack, selection = session.selectedTracks, revision = session.revision
        let cached = try await TimelinePlaybackSource.prepare(session.project)
        session.cachedPlayback = cached
        try #require(session.perform(all ? .previewCutAllTracks : .previewCut))
        await session.playbackRequest?.value
        try #require(player.isRunning && session.errorMessage == nil)
        #expect(session.status == "Previewing cut" && session.speechState == .playing)
        let expectedRange = ripple ? 2..<7 : 2..<12
        #expect(player.bounds == expectedRange)
        let heard = player.samples
        #expect(heard[0][2] == (ripple ? Float(9) / 32 : 0))
        #expect(heard[1][2] == (all ? (ripple ? Float(6) / 16 : 0) : Float(11) / 16))
        player.currentFrame = 5
        #expect(session.currentPosition() == 12)
        #expect(session.perform(.stop))
        #expect(session.revision == revision && !undo.canUndo && session.position == 12 && session.selection == 4..<9)
        #expect(session.selectedTracks == selection && session.keyboardFocusTrack == focused)
        #expect(session.cachedPlayback === cached)
        try #require(session.perform(all ? .deleteAllTracks : .deleteSelection))
        let edited = try await TimelineMixer.render(session.project, within: expectedRange)
        #expect(heard == (0..<2).map { edited.samples(channel: $0, in: 0..<edited.frameCount) })
    }

    @Test(arguments: [false, true])
    func previewThroughMasterEffectMatchesEditedMix(includingTail: Bool) async throws {
        defer { close() }
        let frames = 3000, id = UUID(), rate = 48_000.0
        let audio = try AudioClip(samples: [(0..<frames).map { $0 % 160 == 0 ? 0.75 : 0 }], sampleRate: rate)
        let voice = TimelineTrack(name: "Dialogue", regions: [.init(asset: id, name: "Pulses", start: 0, source: 0..<frames)])
        var project = TimelineProject(sampleRate: rate, tracks: [voice], assets: [id: audio])
        let delay = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                     subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        project.masterInserts = [PluginInsert(descriptor: delay, parameters: [String(kDelayParam_DelayTime): 0.01,
                                                                             String(kDelayParam_Feedback): 0,
                                                                             String(kDelayParam_WetDryMix): 100])]
        session.load(project)
        let unavailable = try await session.pluginCheck?.value
        try #require(unavailable?.isEmpty == true)
        defaults.set(true, forKey: "cutPreviewLinked")
        defaults.set(0.01, forKey: "markerPreviewSeconds")
        session.selection = 600..<(includingTail ? frames : 1030)
        try #require(session.perform(.previewCut))
        await session.playbackRequest?.value
        try #require(player.isRunning)
        #expect(player.bounds == 120..<1080)
        let heard = player.samples
        try #require(session.perform(.stop) && session.perform(.deleteSelection))
        let edited = try await TimelineMixer.render(session.project)
        let expected = edited.samples(channel: 0, in: player.bounds)
        #expect(expected.contains { abs($0) > 0.1 })
        if includingTail {
            let afterLastRegion = session.duration - player.bounds.lowerBound
            #expect(expected[afterLastRegion...].contains { abs($0) > 0.1 })
        }
        for channel in heard {
            #expect(channel.count == expected.count)
            #expect(zip(channel, expected).allSatisfy { abs($0 - $1) < 0.00001 })
        }
    }

    @Test func unavailablePreviewFollowsCutTargetsAndSurroundingTime() throws {
        defer { close() }
        try loadMix()
        session.passageChannel = .left
        #expect(!session.canPerform(.previewCut) && session.canPerform(.previewCutAllTracks))
        session.passageChannel = .both
        session.updateTrack(session.project.tracks[1].id, action: "Lock Music") { $0.locked = true }
        #expect(session.canPerform(.previewCut) && !session.canPerform(.previewCutAllTracks))
        session.selection = 0..<session.duration
        #expect(!session.perform(.previewCut))
        session.selection = 2..<2
        #expect(!session.perform(.previewCut))
        session.selection = 4..<9
        session.busy = true
        #expect(!session.perform(.previewCut) && !session.perform(.previewCutAllTracks))
    }

    @Test func stoppingBeforePreparationCompletesKeepsTheEditPosition() async throws {
        defer { close() }
        try loadMix()
        try #require(session.perform(.previewCut))
        let pending = try #require(session.playbackRequest)
        try #require(session.perform(.playPause))
        await pending.value
        #expect(!player.isRunning && session.status == "Paused")
        #expect(session.position == 12 && session.selection == 4..<9 && !undo.canUndo)
    }

    @Test func previewEndsAtTheAvailableEdgeAndOrdinaryPlayUsesTheUncutProject() async throws {
        defer { close() }
        try loadMix()
        // Place the cut near the project end so there is only preceding context. When this brief audition
        // completes, ordinary Play should restart in the unedited mix.
        session.selection = 9..<15
        try #require(session.perform(.previewCutAllTracks))
        await session.playbackRequest?.value
        try #require(player.isRunning)
        #expect(player.bounds == 7..<9)
        player.isRunning = false
        await session.ticker?.value
        #expect(session.status == "Paused" && session.position == 12 && session.selection == 9..<15)
        try #require(session.perform(.play))
        await session.playbackRequest?.value
        #expect(player.bounds == 12..<15)
        let uncut: [Float] = [0.375, 0.40625, 0.4375]
        #expect(player.samples[0] == uncut)
    }

    @Test func removingTheOnlyLateClipHasNoJoinToPreview() throws {
        defer { close() }
        let asset = UUID(), audio = try AudioClip(samples: [[0.5, 0.25]], sampleRate: 10)
        let track = TimelineTrack(name: "Voice", regions: [.init(asset: asset, name: "Take", start: 4, source: 0..<2)])
        session.load(TimelineProject(sampleRate: 10, tracks: [track], assets: [asset: audio]))
        session.selection = 4..<6
        #expect(!session.canPerform(.previewCut) && !session.perform(.previewCutAllTracks))
        defaults.set(false, forKey: "closeGapAfterDelete")
        #expect(session.canPerform(.previewCut))
    }

    @Test(arguments: [true, false])
    func changingTheProposedEditStopsItsOldPreview(changeTracks: Bool) async throws {
        defer { close() }
        try loadMix()
        try #require(session.perform(.previewCut))
        await session.playbackRequest?.value
        try #require(player.isRunning)
        if changeTracks { session.selectTrack(session.project.tracks[1].id) }
        else { session.selection = 2..<8 }
        #expect(!player.isRunning && session.status == "Paused" && session.position == 12)
    }

    @Test(arguments: [true, false])
    func playheadAuditionPlaysTheMixWithoutMovingTheEditPosition(before: Bool) async throws {
        defer { close() }
        try loadMix()
        let command: EditorCommand = before ? .playBeforePlayhead : .playAfterPlayhead
        let expected = before ? 2..<12 : 12..<15
        try #require(session.perform(command))
        await session.playbackRequest?.value
        try #require(player.isRunning)
        #expect(player.bounds == expected)
        #expect(player.samples == [expected.map { Float($0) / 32 }, expected.map { Float(15 - $0) / 16 }])
        player.currentFrame = expected.upperBound
        #expect(session.currentPosition() == 12)
        player.isRunning = false
        await session.ticker?.value
        #expect(session.status == "Paused" && session.position == 12 && session.selection == 4..<9 && !undo.canUndo)
    }

    @Test func playheadAuditionRequiresAudioOnItsSide() throws {
        defer { close() }
        #expect(!session.canPerform(.playBeforePlayhead) && !session.canPerform(.playAfterPlayhead))
        try loadMix()
        session.seek(0)
        #expect(!session.canPerform(.playBeforePlayhead) && session.canPerform(.playAfterPlayhead))
        session.seek(session.duration)
        #expect(session.canPerform(.playBeforePlayhead) && !session.canPerform(.playAfterPlayhead))
        session.busy = true
        #expect(!session.canPerform(.playBeforePlayhead) && !session.canPerform(.playAfterPlayhead))
    }

    @Test func stopAndReturnCanCancelPlaybackThatIsStillPreparing() async throws {
        defer { close() }
        try loadMix()
        try #require(session.perform(.playSelection))
        // Capture the exact preparation task, issue Stop and Return, then await it. The old task must never
        // start playback after the return restores the original playhead.
        let pending = try #require(session.playbackRequest)
        #expect(session.position == 4 && session.status == "Preparing playback")
        #expect(session.perform(.stopAndReturn))
        await pending.value
        #expect(!player.isRunning && session.position == 12 && session.selection == 4..<9 && session.status == "Stopped")
    }

    @Test func stopAndReturnKeepsTheOriginWhenPlaybackRestartsAfterSeek() async throws {
        defer { close() }
        try loadMix()
        session.seek(2)
        try #require(session.perform(.play))
        await session.playbackRequest?.value
        try #require(player.isRunning)
        session.seek(6)
        await session.playbackRequest?.value
        #expect(player.isRunning && player.currentFrame == 6)
        #expect(session.perform(.stopAndReturn))
        #expect(session.position == 2 && !player.isRunning)
    }
}
