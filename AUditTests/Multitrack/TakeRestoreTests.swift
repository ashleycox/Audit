import AppKit
import AVFAudio
import CoreAudio
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TakeRestoreTests {
    private func fixture(in directory: URL, first: UUID, second: UUID) throws -> RecoverableTake {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = RecordingRoute(source: .device("Interface"), firstChannel: 0, channels: 1)
        let routes = [ArmedInput(track: first, route: source, name: "Host"),
                      ArmedInput(track: second, route: .init(source: .device("Interface"), firstChannel: 1, channels: 1), name: "Guest")]
        let manifest = RecordingSession.TakeManifest(sampleRate: 48_000, routes: routes, offsets: [0, 1], startFrame: 480,
                                                    timingCorrections: [12, -24], measuredStartFrame: 504)
        try JSONEncoder().encode(manifest).write(to: directory.appending(path: "Routes.json"))
        let left = [Float](repeating: 0.25, count: 240), right = [Float](repeating: -0.5, count: 240)
        try TimelinePCM.write(.init(samples: [left, right], sampleRate: 48_000), to: directory.appending(path: "Take.caf"))
        return RecoverableTake(id: directory, date: .now, seconds: 0.005, bytes: 3000, finished: false)
    }

    @Test func audibleEndOfLeadInAndFirstBackingSampleShareTheCapturePunch() throws {
        // Give the cue and backing different latencies. Their scheduling times should compensate separately
        // so the last audible lead-in beat and first audible backing sample meet at the capture punch.
        let cueLatency = 0.012, backingLatency = 0.088, duration = 1.5
        let times = try RecordingCueTimes(now: 5_000_000, duration: duration, cueLatency: cueLatency, backingLatency: backingLatency)
        #expect(times.cue + AVAudioTime.hostTime(forSeconds: cueLatency) + AVAudioTime.hostTime(forSeconds: duration) == times.punch)
        #expect(times.backing + AVAudioTime.hostTime(forSeconds: backingLatency) == times.punch)
    }

    @Test func finalisingAndRestoringARoutedTakeShareTheRawSamples() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mono = UUID(), stereo = UUID()
        let routes = [
            ArmedInput(track: mono, route: .init(source: .device("Input"), firstChannel: 2, channels: 1)),
            ArmedInput(track: stereo, route: .init(source: .device("Input"), firstChannel: 0, channels: 2))
        ]
        let manifest = RecordingSession.TakeManifest(sampleRate: 48_000, routes: routes, offsets: [2, 0], startFrame: 0)
        let tail = [(0.25).nextUp, (-0.25).nextDown, Double.leastNonzeroMagnitude]
        let edge = try AudioClip(stored: tail.withUnsafeBytes { Data($0) }, frames: 1, rate: 48_000, channels: 3)
        let lead = try AudioClip.silence(frames: 140_000, sampleRate: 48_000, channels: 3)
        let source = try AudioClip.joining([lead, edge], sampleRate: 48_000, channels: 3)
        try TimelinePCM.write(source, to: folder.appending(path: "Take.caf"))
        try JSONEncoder().encode(manifest).write(to: folder.appending(path: "Routes.json"))
        let take = RecoverableTake(id: folder, date: .now, seconds: nil, bytes: 0, finished: true)
        let recovery = try await RestorableTake.read(take)
        let metrics = AudioWorkMetrics()
        try await AudioWorkMetrics.$current.withValue(metrics) {
            let live = try manifest.capturedTracks(from: recovery.clip, inserts: [:])
            #expect(live[0].audio.interleaved(140_000..<140_001) == [tail[2]])
            #expect(live[1].audio.interleaved(140_000..<140_001) == Array(tail.prefix(2)))
            let restored = try await recovery.prepare(in: .init(), mapping: [mono: .newTrack, stereo: .newTrack])
            let region = try #require(restored.project.tracks.last?.regions.first)
            #expect(restored.project.assets[region.asset]?.interleaved(140_000..<140_001) == Array(tail.prefix(2)))
            #expect(metrics.counts.scratchPCMBytes == 0)
        }
        #expect(try AudioFiles.read(take.audio).interleaved(140_000..<140_001) == tail)
    }

    @Test func callbackStartsAtTheExactFrameWithinTheFirstBufferThatCrossesThePunch() throws {
        let rate = AudioGetHostClockFrequency() / 1000
        let gate = try CaptureWriteGate(maximumDuration: 5 / rate, sampleRate: rate, waitsForCue: true)
        #expect(gate.prefixBeforePunch(16, hostTime: 7000) == 16)
        gate.open(at: 10_500)
        #expect(gate.prefixBeforePunch(4, hostTime: nil) == 4)
        #expect(gate.prefixBeforePunch(4, hostTime: 6000) == 4)
        let skip = gate.prefixBeforePunch(8, hostTime: 7000)
        let taken = gate.accepted(8 - skip, written: 0)
        #expect(skip == 4 && taken == 4)
        #expect(gate.hostTime(atOffset: skip, from: 7000) == 11_000)
        #expect(gate.prefixBeforePunch(8, hostTime: 15_000) == 0)
        #expect(gate.accepted(8, written: Int64(taken)) == 1)
        gate.setPaused(true)
        #expect(gate.accepted(8, written: 0) == 0)
    }

    @Test func firstImpulseAtThePunchIsWrittenToFrameZeroInTheDryCAF() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let rate = 48_000.0
        let gate = try CaptureWriteGate(maximumDuration: 2 / rate, sampleRate: rate, waitsForCue: true)
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true))
        var ref: ExtAudioFileRef?
        try TimelinePCM.check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, format.streamDescription, nil, 0, &ref))
        defer { if let ref { ExtAudioFileDispose(ref) } }
        let file = try #require(ref)
        try TimelinePCM.check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), format.streamDescription))
        try TimelinePCM.check(ExtAudioFileWriteAsync(file, 0, nil))
        var signal: [Float] = [-0.25, -0.25, -0.25, -0.25, 1, -1, 0.25, 0.5, -0.25, -0.25]
        gate.open(at: 1000 + AVAudioTime.hostTime(forSeconds: 1.5 / rate))
        let skip = gate.prefixBeforePunch(5, hostTime: 1000)
        try signal.withUnsafeMutableBytes { data in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(data.count), mData: data.baseAddress))
            try withUnsafeMutablePointer(to: &list) { list in
                let buffers = UnsafeMutableAudioBufferListPointer(list)
                try TimelinePCM.check(HardwareRecorder.write(buffers, from: skip, count: gate.accepted(5 - skip, written: 0), to: file))
                #expect(buffers[0].mData == data.baseAddress && buffers[0].mDataByteSize == data.count)
            }
        }
        let status = ExtAudioFileDispose(file)
        ref = nil
        try TimelinePCM.check(status)
        let captured = try AudioFiles.read(url)
        #expect(captured.frameCount == 2 && captured.interleaved(0..<2) == [1, -1, 0.25, 0.5])
    }

    @Test func unfinishedInputsAreAuditionedSeparatelyAndBothPlacementsUndoTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = UUID(), second = UUID()
        let take = try fixture(in: folder, first: first, second: second)
        let original = try Data(contentsOf: take.audio)
        let content = try await RestorableTake.read(take)
        // Give the two recorded inputs different values to verify isolated audition before placement.
        // Restoring both inputs is one edit, and the recovery source stays unchanged.
        let host = try await content.audition(content.inputs[0]), guest = try await content.audition(content.inputs[1])
        #expect(host.interleaved(0..<2) == [0.25, 0.25])
        #expect(guest.interleaved(0..<2) == [-0.5, -0.5])
        let session = TimelineSession(), undo = UndoManager()
        defer { session.close() }
        session.undoManager = undo
        session.load(.init(sampleRate: 48_000, tracks: [.init(id: first, name: "Renamed host", gainDB: -9)]))
        let mapping = content.defaultMapping(in: session.project)
        #expect(mapping[first] == .track(first) && mapping[second] == .newTrack)
        let edit = try await content.prepare(in: session.project, mapping: mapping)
        try session.restoreTake(edit, revision: session.revision)
        #expect(session.project.tracks.map(\.name) == ["Renamed host", "Guest"])
        #expect(session.project.tracks.map { $0.regions.first?.start } == [492, 528])
        #expect(session.project.tracks[0].gainDB == -9)
        #expect(session.selection == 492..<768 && session.selectedTracks == [first, second])
        undo.undo()
        #expect(session.project.tracks.map(\.id) == [first] && session.project.tracks[0].regions.isEmpty)
        #expect(try Data(contentsOf: take.audio) == original)
    }

    @Test func restoringToAnotherRateScalesThePositionAndRetainsOnlyTheChosenInput() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = UUID(), second = UUID()
        let take = try fixture(in: folder, first: first, second: second)
        let content = try await RestorableTake.read(take)
        let edit = try await content.prepare(in: .init(sampleRate: 24_000), mapping: [first: .skip, second: .newTrack])
        let track = try #require(edit.project.tracks.first), region = try #require(track.regions.first)
        #expect(edit.project.tracks.count == 1 && track.name == "Guest")
        #expect(region.start == 264 && region.source.count == 120)
        #expect(edit.project.assets[region.asset]?.sampleRate == 24_000)
    }

    @Test func oldManifestsUseTheirSavedPunchFrameAndTrackID() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = UUID(), second = UUID()
        let take = try fixture(in: folder, first: first, second: second)
        let url = folder.appending(path: "Routes.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json.removeValue(forKey: "measuredStartFrame")
        json.removeValue(forKey: "timingCorrections")
        var routes = try #require(json["routes"] as? [[String: Any]])
        for i in routes.indices { routes[i].removeValue(forKey: "name") }
        json["routes"] = routes
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let content = try await RestorableTake.read(take)
        #expect(content.startFrame == 480 && content.inputs[0].correction == 0 && content.inputs[0].name == "Input 1")
        #expect(content.defaultMapping(in: .init(tracks: [.init(id: second, name: "Guest")]))[second] == .track(second))
    }

    @Test(.serialized, arguments: [false, true])
    func restoringFromTheSheetUpdatesAnOpenProjectOrCreatesANewOne(existing: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = UUID()
        let take = try fixture(in: directory, first: first, second: UUID())
        let owner = ApplicationActions.lastEditorWindow
        let existingProject: TimelineDocument? = existing ? TimelineDocument() : nil
        if let existingProject {
            existingProject.fileType = SoundDocument.projectType
            existingProject.makeWindowControllers()
            existingProject.session?.load(.init(tracks: [.init(id: first, name: "Original host track")]))
            NSDocumentController.shared.addDocument(existingProject)
        }
        ApplicationActions.lastEditorWindow = existingProject?.windowControllers.first?.window
        defer { ApplicationActions.lastEditorWindow = owner; existingProject?.close() }
        var restored: NSDocument?
        let controller = ShortcutSurface.hosting(RestoreTakeSheet(take: take) { restored = $0 })
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close(); if existingProject == nil { restored?.close() } }
        window.setContentSize(.init(width: 530, height: 400))
        let view = controller.view
        func pressRestore() -> Bool {
            view.layoutSubtreeIfNeeded()
            let controls = InterfaceShortcuts().controls(in: window)
            guard controls.contains(where: { $0.target.title.contains("Audition Host") }) else { return false }
            return controls.first { $0.target.title.hasSuffix("Restore — Activate") }?.perform() ?? false
        }
        let limit = ContinuousClock.now + .seconds(8)
        while !pressRestore() {
            try #require(ContinuousClock.now < limit, "The sheet did not expose its Restore action.")
            await Task.yield()
        }
        while restored == nil {
            try #require(ContinuousClock.now < limit, "The action did not create a project.")
            await Task.yield()
        }
        let project = try #require(restored?.activeTimeline)
        #expect(project.project.tracks.map(\.name) == [existing ? "Original host track" : "Host", "Guest"])
        if existing { #expect(restored === existingProject) }
        #expect(project.undoManager?.canUndo == true)
        #expect(restored?.windowControllers.first?.window?.isVisible == false)
        if !existing, let folder = ProcessInfo.processInfo.environment["AUDIT_RESTORE_PREVIEWS"] {
            for (name, width, height, appearance) in [
                ("compact", 480, 340, NSAppearance.Name.aqua), ("large", 800, 530, .darkAqua)
            ] {
                window.setContentSize(.init(width: width, height: height))
                window.appearance = NSAppearance(named: appearance)
                view.layoutSubtreeIfNeeded()
                let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "restore-" + name + ".png"))
            }
        }
    }
}

extension TakeRestoreTests {
    @Test func concurrentTracksRemainSampleAccurateAcrossSeveralRolloverBoundaries() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let routes = [ArmedInput(track: UUID(), route: .init(source: .device("Interface"), firstChannel: 0, channels: 1)),
                      ArmedInput(track: UUID(), route: .init(source: .device("Interface"), firstChannel: 1, channels: 1))]
        let manifest = RecordingSession.TakeManifest(sampleRate: 48_000, routes: routes, offsets: [0, 1], startFrame: 0)
        try JSONEncoder().encode(manifest).write(to: folder.appending(path: "Routes.json"))
        let writer = try TakeSegmentWriter(folder: folder, frames: 97, rate: 48_000, channels: 2)
        let queue = try ArmedCapture(plan: CapturePlan(), rate: 48_000, channels: 2, route: 0..<1, limit: nil) { data, n, _ in
            writer.write(data, count: n)
        }
        let left = (0..<1021).map { Float($0 + 1) / 1024 }
        let right = left.map { -$0 }
        let packed = zip(left, right).flatMap { [$0, $1] }
        #expect(queue.receive(packed, frames: left.count, paused: false) == noErr)
        queue.finish()
        #expect(writer.close() == noErr)
        #expect(queue.storedFrames == 1021 && writer.written == 1021)
        let take = RecoverableTake(id: folder, date: .now, seconds: nil, bytes: 0, finished: false)
        let parts = try TakeSegments(take.audio)
        #expect(parts.parts.count == 11 && parts.frames == left.count)
        let clip = try await RestorableTake.read(take).clip
        #expect(clip.samples(channel: 0, in: 0..<clip.frameCount) == left)
        #expect(clip.samples(channel: 1, in: 0..<clip.frameCount) == right)
        let excerpt = try parts.excerpt(88..<203, selecting: 1..<2)
        #expect(excerpt.samples(channel: 0, in: 0..<115) == Array(right[88..<203]))
        try FileManager.default.removeItem(at: TakeSegments.url(in: folder, index: 4))
        let partial = try TakeSegments(take.audio)
        #expect(partial.incomplete && partial.frames == 291)
        let recovered = try await RestorableTake.read(take)
        #expect(recovered.clip.frameCount == 291)
    }

    @Test func takeNamesAreAllocatedWithoutReplacingAnExistingFolder() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("{track}-{counter}", forKey: "takePattern")
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let policy = TakeFilePolicy(defaults)
        let first = try policy.reserve(in: root, tracks: ["Interview/Room"])
        try Data([11]).write(to: first.appending(path: "original"))
        let second = try policy.reserve(in: root, tracks: ["Interview/Room"])
        #expect(first.lastPathComponent == "Interview-Room-001" && second.lastPathComponent == "Interview-Room-002")
        #expect(try Data(contentsOf: first.appending(path: "original")) == Data([11]))
        #expect(RecordingReadings.remaining(bytes: 4_840_000, reserve: 1_000_000, channels: 2, rate: 48_000) == 10)
    }
}

extension TakeRestoreTests {
    @Test func interruptionLinksTheCorrectChannelToARecoverablePrefixAndVerifiedCopy() async throws {
        let parent = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = parent.appending(path: "Recorded Takes")
        let folder = root.appending(path: "Interview-001")
        let archive = parent.appending(path: "Archive")
        let first = UUID(), second = UUID()
        let take = try fixture(in: folder, first: first, second: second)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: false)
        let health = TakeHealth(frames: 240, parts: 1, elapsed: 6, remainingBytes: 10_000_000, peak: 1, overloads: 1,
                                interruption: "The input stopped delivering audio.")
        try JSONEncoder().encode(health).write(to: folder.appending(path: "Interrupted"))
        let warnings: [RecordingHistory.Entry] = [
            .init(kind: .warning, range: 0..<1, text: "Input remained below the quiet threshold",
                  source: "Host · Channel 1", channelRange: 0..<1, track: first),
            .init(kind: .warning, range: 100..<101, text: "Input reached full scale",
                  source: "Guest · Channel 2", channelRange: 1..<2, track: second),
            .init(kind: .warning, range: 239..<240, text: "The input stopped delivering audio.",
                  source: "Recording input", channelRange: 0..<1)
        ]
        var history = RecordingHistory(sampleRate: 48_000, entries: warnings)
        try JSONEncoder().encode(history).write(to: RecordingHistory.location(in: folder))
        let closed = try #require(TakeRecovery.list(in: root).first)
        #expect(closed.finished == false && closed.health?.overloads == 1)
        #expect(closed.account.contains("original recording stays"))
        history.take = closed
        let review = try #require(RecordingWarningReview(history: history, position: { $0.range.lowerBound }))
        #expect(review.take?.id.standardizedFileURL.path == take.id.standardizedFileURL.path)
        #expect(review.warnings[1].position == 100)
        let excerpt = try await RecordingHistorySheet.excerpt(from: closed.audio, row: warnings[1], rate: history.sampleRate)
        #expect(excerpt.interleaved(0..<240) == Array(repeating: -0.5, count: 240))
        try await TakeRecovery.archive(closed, under: archive)
        let copy = archive.appending(path: folder.lastPathComponent)
        try TakeRecovery.verify(folder, copy: copy, requireCompletion: false)
        #expect(throws: (any Error).self) { try TakeRecovery.verify(folder, copy: copy) }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Archive.bookmark").path))
        let projected = try await RestorableTake.read(closed)
        #expect(projected.clip.frameCount == 240 && projected.inputs.map(\.id) == [first, second])
    }

    @Test func aMissingFinalPartAndLiveLeasesPreventRetirement() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Take")
        _ = try fixture(in: folder, first: UUID(), second: UUID())
        let health = TakeHealth(frames: 480, parts: 2, elapsed: 1, remainingBytes: nil, peak: 0.7, overloads: 0, interruption: nil)
        try JSONEncoder().encode(health).write(to: folder.appending(path: "Finished"))
        let take = try #require(TakeRecovery.list(in: root).first)
        #expect(take.incomplete && !take.finished && take.parts == 1)
        do {
            let held = try TakeRecovery.list(in: root, keepingOpen: true)
            withExtendedLifetime(held) {
                #expect(TakeUse.claim(folder, exclusive: true) == nil)
            }
        }
        let live = try #require(TakeUse.claim(folder, exclusive: true))
        try withExtendedLifetime(live) {
            let visible = try TakeRecovery.list(in: root)
            #expect(visible.isEmpty)
        }
    }

    @Test func reviewInterruptedTakeOffscreen() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = URL.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Recorded Takes/Interview-001")
        _ = try fixture(in: folder, first: UUID(), second: UUID())
        defaults.set(try WorkingFolders.bookmark(for: root), forKey: "takesFolder")
        let samples = try AudioClip.silence(frames: 48_000 * 12, sampleRate: 48_000, channels: 2)
        try FileManager.default.removeItem(at: folder.appending(path: "Take.caf"))
        try TimelinePCM.write(samples, to: folder.appending(path: "Take.caf"))
        let reason = "The recording input stopped delivering audio."
        let health = TakeHealth(frames: samples.frameCount, parts: 1, elapsed: 15, remainingBytes: 20_000_000_000, peak: 1,
                                overloads: 1, interruption: reason)
        try JSONEncoder().encode(health).write(to: folder.appending(path: "Interrupted"))
        let warnings: [RecordingHistory.Entry] = [
            .init(kind: .warning, range: 0..<1, text: "Input remained below the quiet threshold",
                  source: "Host · Channel 1", channelRange: 0..<1),
            .init(kind: .warning, range: 264_000..<264_001, text: "Input reached full scale",
                  source: "Guest · Channel 2", channelRange: 1..<2),
            .init(kind: .warning, range: 575_999..<576_000, text: reason, source: "Recording input", channelRange: 0..<1)
        ]
        let history = RecordingHistory(sampleRate: 48_000, entries: warnings)
        try JSONEncoder().encode(history).write(to: RecordingHistory.location(in: folder))
        let take = try #require(TakeRecovery.list(in: folder.deletingLastPathComponent()).first)
        let event = RecordingHistorySheet(take: take, filter: .warning, event: warnings[1].id)
        let events = NSWindow(contentViewController: ShortcutSurface.hosting(event))
        let browser = NSWindow(contentViewController: ShortcutSurface.hosting(RecoveryBrowser(defaults: defaults)))
        for window in [events, browser] { window.isReleasedWhenClosed = false }
        defer { events.close(); browser.close() }
        browser.setContentSize(.init(width: 540, height: 460))
        events.setContentSize(.init(width: 500, height: 536))
        let deadline = ContinuousClock.now + .seconds(4)
        while !InterfaceShortcuts().controls(in: browser).contains(where: { $0.target.title.contains("Recording History") }) {
            try #require(ContinuousClock.now < deadline)
            browser.contentView?.layoutSubtreeIfNeeded()
            events.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try captureQualityWindow(browser, name: "take-recovery-\(appearance.rawValue)", appearance: appearance)
            try captureQualityWindow(events, name: "take-events-\(appearance.rawValue)", appearance: appearance)
        }
    }
}

extension TakeRestoreTests {
    @Test func retentionSeparatesLocalWarningsFromAnalysisAndProtectsOpenOrInterruptedTakes() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let parent = URL.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: parent) }
        let root = parent.appending(path: "Recorded Takes")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bookmark = try WorkingFolders.bookmark(for: parent)
        let entries: [RecordingHistory.Entry] = [
            .init(kind: .warning, range: 0..<1, text: "Quiet", source: "Host", channelRange: 0..<1),
            .init(kind: .cue, range: 0..<1, text: "User cue", source: "Host", channelRange: 0..<1),
            .init(kind: .caption, range: 0..<100, text: "Hello", source: "Host", channelRange: 0..<1)
        ]
        let history = RecordingHistory(sampleRate: 48_000, entries: entries)
        func prepare(_ name: String, complete: Bool) throws -> RecoverableTake {
            let take = try fixture(in: root.appending(path: name), first: UUID(), second: UUID())
            if complete { try Data().write(to: take.id.appending(path: "Finished")) }
            try JSONEncoder().encode(history).write(to: RecordingHistory.location(in: take.id))
            return take
        }
        let finished = try prepare("Finished", complete: true)
        let interrupted = try prepare("Interrupted", complete: false)
        let busy = try prepare("Open", complete: true)
        let lock = try #require(TakeUse.claim(busy.id))
        defer { withExtendedLifetime(lock) {} }
        #expect(!LocalRetention(defaults).active)
        defaults.set(7, forKey: "eventRetention")
        defaults.set(30, forKey: "analysisRetention")
        let policy = LocalRetention(defaults)
        try await policy.maintain(open: [], bookmark: bookmark, now: Date.now.addingTimeInterval(8 * 86400))
        let early = try await RecordingHistory.read(finished)
        #expect(early.entries.map(\.kind) == [.cue, .caption])
        try await policy.maintain(open: [], bookmark: bookmark, now: Date.now.addingTimeInterval(31 * 86400))
        let late = try await RecordingHistory.read(finished)
        #expect(late.entries.map(\.kind) == [.cue])
        for protected in [interrupted, busy] {
            let kept = try await RecordingHistory.read(protected)
            #expect(kept.entries == entries)
        }
        for take in [finished, interrupted, busy] { #expect(FileManager.default.fileExists(atPath: take.audio.path)) }
    }

    @Test func cachePruningPreservesSourceSamplesAndReportsTheRemainingBudget() async throws {
        let cache = WaveformPeakCache(byteLimit: 1_048_576)
        let clip = try AudioClip(samples: [[Float](repeating: 0.4, count: 1000)], sampleRate: 48_000)
        let first = try await cache.peaks(clip: clip, range: 0..<1000, width: 8)
        #expect(await cache.usage.bytes > 0)
        await cache.clear(limit: 0)
        #expect(await cache.usage.bytes == 0)
        let second = try await cache.peaks(clip: clip, range: 0..<1000, width: 8)
        #expect(first.channels[0][0].high == second.channels[0][0].high)
        #expect(await cache.usage.limit == 0)
        #expect(await cache.usage.bytes == 0)
    }
}

extension TakeRestoreTests {
    @Test(arguments: [false, true])
    func replacementAfterInspectionCannotSubstituteDifferentAudio(split: Bool) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try fixture(in: folder, first: UUID(), second: UUID())
        let target = TakeSegments.url(in: folder, index: split ? 2 : 1)
        if split { try FileManager.default.copyItem(at: take.audio, to: target) }
        let checked = try TakeSegments(take.audio)
        // Match rate, duration and channel count. Shape alone cannot
        // identify a part that was replaced after the review opened.
        try FileManager.default.removeItem(at: target)
        try TimelinePCM.write(.silence(frames: 240, sampleRate: 48_000, channels: 2), to: target)
        #expect(throws: (any Error).self) { try checked.audio() }
        #expect(throws: (any Error).self) { try checked.excerpt((checked.frames - 1)..<checked.frames, selecting: 1..<2) }
    }

    @Test func damagedCompletionRecordCannotQualifyForAutomaticRemoval() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = folder.appending(path: "Interview")
        _ = try fixture(in: take, first: UUID(), second: UUID())
        let marker = take.appending(path: "Finished")
        try Data("{\"frames\":".utf8).write(to: marker)
        let damaged = try #require(TakeRecovery.list(in: folder).first)
        #expect(!damaged.finished)
        #expect(try TakeSegments(damaged.audio).audio().frameCount == 240)
        // Legacy recordings used an empty marker. That deliberate format
        // must remain distinct from a truncated modern health record.
        try Data().write(to: marker)
        #expect(try TakeRecovery.list(in: folder).first?.finished == true)
    }

    @Test(arguments: ["Take-000002.caf", "Interrupted"])
    func extraRecordingPartOrInterruptionInvalidatesArchiveVerification(extra: String) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try fixture(in: folder.appending(path: "Interview"), first: UUID(), second: UUID())
        try Data().write(to: take.id.appending(path: "Finished"))
        let copy = folder.appending(path: "Copy")
        try FileManager.default.copyItem(at: take.id, to: copy)
        try TakeRecovery.verify(take.id, copy: copy)
        try FileManager.default.copyItem(at: take.audio, to: copy.appending(path: extra))
        #expect(throws: (any Error).self) { try TakeRecovery.verify(take.id, copy: copy) }
    }
}

extension TakeRestoreTests {
    @Test func archiveCannotDependOnAnotherNameForTheSameRecording() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let take = try fixture(in: root.appending(path: "Interview"), first: UUID(), second: UUID())
        try Data().write(to: take.id.appending(path: "Finished"))
        let archive = root.appending(path: "Archive")
        try FileManager.default.copyItem(at: take.id, to: archive)
        let member = archive.appending(path: "Take.caf")
        try FileManager.default.removeItem(at: member)
        // Although the bytes compare equal, editing the local recording
        // would edit this supposed archive too.
        try FileManager.default.linkItem(at: take.audio, to: member)
        #expect(throws: CocoaError.self) { try TakeRecovery.verify(take.id, copy: archive) }
    }

    @Test func identicalButUnrestorableRoutingCannotAuthoriseTakeRemoval() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let take = try fixture(in: root.appending(path: "Interview"), first: UUID(), second: UUID())
        try Data().write(to: take.id.appending(path: "Finished"))
        let routes = take.id.appending(path: "Routes.json")
        // Two real channels exist. An apparently valid manifest asks for a
        // third, which makes both the original and its exact copy unusable.
        var manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: routes)) as? [String: Any])
        manifest["offsets"] = [0, 2]
        try JSONSerialization.data(withJSONObject: manifest).write(to: routes)
        let copy = root.appending(path: "Archive")
        try FileManager.default.copyItem(at: take.id, to: copy)
        await #expect(throws: TimelineFailure.self) { try await RestorableTake.read(take) }
        #expect(throws: TimelineFailure.self) { try TakeRecovery.verify(take.id, copy: copy) }
        // Keep raw audio available for a manual recovery even when routing
        // information is damaged.
        #expect(try await TakeRecovery.audition(take).interleaved(0..<1) == [0.25, -0.5])
    }
}
