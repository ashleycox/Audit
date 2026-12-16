import AppKit
import AVFAudio
import AudioToolbox
import Darwin
import Foundation
import XCTest
@testable import AUdit

/// Run explicitly in an optimised background test host. The entire hour contains real samples.
/// The standard workload reuses media. The independent-source workload uses local storage or an optional RAM disk.
final class AudioPerformanceBenchmarks: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        // A direct test invocation outside the performance plan must not
        // unexpectedly allocate several hours of temporary audio.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AUDIT_RUN_AUDIO_BENCHMARK"] == "1", "Run the AUdit Performance test plan.")
    }

    func testDenseOneHourEditingSession() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rate = 48_000, minute = rate * 60
        let signal = (0..<rate).map { Float(0.125 * sin(2 * .pi * 440 * Double($0) / Double(rate))) }
        let second = try AudioClip(samples: [signal, signal.map { $0 * 0.5 }], sampleRate: Double(rate))
        var fixture = try AudioClip.joining(Array(repeating: second, count: 60), sampleRate: Double(rate), channels: 2)
        fixture.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 16, floatingPoint: false, metadata: [:], channelLayout: nil)
        let input = directory.appending(path: "Minute.wav")
        try AudioFiles.write(fixture, to: input, encoding: .wave)

        let metrics = AudioWorkMetrics()
        try await AudioWorkMetrics.$current.withValue(metrics) {
            var start = ContinuousClock.now
            let opened = try AudioFiles.read(input)
            print("Open one minute", start.duration(to: .now), "scratch PCM bytes", metrics.counts.scratchPCMBytes)
            let hour = try AudioClip.joining(Array(repeating: opened, count: 60), sampleRate: Double(rate), channels: 2)
            XCTAssertTrue(hour.frameCount == minute * 60)
            let id = UUID()
            let tracks = (1...4).map { index in
                TimelineTrack(name: "Track " + String(index),
                              regions: (0..<60).map { index in
                                  TimelineRegion(asset: id, name: "Passage", start: minute * index, source: 0..<minute)
                              }, format: .stereo)
            }
            var project = TimelineProject(sampleRate: Double(rate), tracks: tracks, assets: [id: opened])
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096))
            let before = try usage()
            let ioBefore = try Self.ioUsage()
            start = .now
            let playback = try await TimelinePlaybackSource.prepare(project)
            buffer.frameLength = buffer.frameCapacity
            let cursor = 30 * minute
            let ready = try playback.fill(buffer, within: cursor..<(cursor + Int(buffer.frameLength)))
            XCTAssertTrue(ready)
            XCTAssertNotEqual(buffer.floatChannelData![0][100], 0)
            print("Cold Play to first available PCM at minute 30", start.duration(to: .now))

            start = .now
            var overBudget = 0
            for offset in stride(from: 0, to: hour.frameCount, by: Int(buffer.frameCapacity)) {
                let count = min(Int(buffer.frameCapacity), hour.frameCount - offset)
                buffer.frameLength = UInt32(count)
                let blockStart = ContinuousClock.now
                guard try playback.fill(buffer, within: offset..<(offset + count)) else { throw AudioEditError.invalidFormat }
                if blockStart.duration(to: .now) > .seconds(Double(count) / Double(rate)) { overBudget += 1 }
            }
            print("Feed all four tracks for one hour", start.duration(to: .now), "blocks exceeding audio duration", overBudget)
            let scratchBeforeRMS = metrics.counts.scratchPCMBytes
            start = .now
            let readings = try LevelAnalysis.readings(hour, channels: [0, 1], loudness: false, includeRange: false)
            XCTAssertTrue(readings.combined.level != nil && metrics.counts.scratchPCMBytes == scratchBeforeRMS)
            print("Measure stereo RMS over one hour", start.duration(to: .now), "PCM bytes written", metrics.counts.scratchPCMBytes - scratchBeforeRMS)
            start = .now
            let peaks = try await WaveformPeaks.build(clip: hour, range: 0..<hour.frameCount, width: 1440)
            XCTAssertTrue(peaks.channels[0].count == 1440)
            print("Build one-hour overview", start.duration(to: .now))
            let after = try usage()
            let ioAfter = try Self.ioUsage()
            print("Workload filesystem logical writes", ioAfter.ri_logical_writes - ioBefore.ri_logical_writes,
                  "bytes charged to disk I/O", ioAfter.ri_diskio_byteswritten - ioBefore.ri_diskio_byteswritten,
                  "process peak footprint", ioAfter.ri_lifetime_max_phys_footprint)
            print("Playback, measurement and overview CPU seconds", cpuSeconds(after) - cpuSeconds(before),
                  "peak resident bytes", after.ru_maxrss)
            let package = directory.appending(path: "Session.auditproject")
            let firstSave = try TimelineArchive.write(project, to: package)
            print("First portable project save, encoded media bytes", firstSave.encodedBytes)
            XCTAssertEqual(firstSave.encodedBytes, Int64(minute * 2 * MemoryLayout<Int16>.stride))
            project.tracks[0].name = "Renamed"
            start = .now
            let writes = try TimelineArchive.write(project, to: package)
            print("Rename and resave", start.duration(to: .now), "encoded media bytes", writes.encodedBytes,
                  "copied media bytes", writes.copiedBytes, "cloned media bytes", writes.clonedBytes)
            XCTAssertTrue(writes.encodedBytes == 0)
            print("All operations, total scratch PCM bytes", metrics.counts.scratchPCMBytes)
        }
    }

    /// Use local temporary storage by default. A RAM disk can isolate I/O costs.
    /// The four hour-long PCM16 files use separate counter ranges and no repeated source regions.
    func testFourDistinctHourLongStereoSources() async throws {
        let environment = ProcessInfo.processInfo.environment
        let volume: URL
        if let path = environment["AUDIT_BENCHMARK_RAM_VOLUME"], !path.isEmpty {
            // A requested RAM disk is an explicit measurement condition.
            // Never silently substitute the system volume for an invalid path.
            volume = URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL
            guard try mountedRAMVolumes().contains(volume.path) else {
                XCTFail("AUDIT_BENCHMARK_RAM_VOLUME must name the mount point of a RAM disk.")
                return
            }
            print("Independent sources on RAM disk")
        } else {
            volume = .temporaryDirectory
            print("Independent sources in temporary storage")
        }
        let capabilities = try volume.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeSupportsFileCloningKey])
        guard capabilities.volumeSupportsFileCloning == true else {
            XCTFail("Use an APFS test volume that supports immutable file clones.")
            return
        }
        let free = capabilities.volumeAvailableCapacity ?? 0
        let rate = 48_000, frames = 3_600 * rate, minute = 60 * rate
        guard free > frames * 4 * 4 + 32 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        let directory = volume.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = (0..<4).map { directory.appending(path: "Track-\($0).wav") }
        let generation = ContinuousClock.now
        for (track, url) in files.enumerated() { try writeFixture(url, track: track, frames: frames, rate: rate) }
        let generated = generation.duration(to: .now)
        let metrics = AudioWorkMetrics()
        try await AudioWorkMetrics.$current.withValue(metrics) {
            let opening = ContinuousClock.now
            var project = TimelineProject(sampleRate: Double(rate))
            for (track, url) in files.enumerated() {
                let clip = try LinearPCM.read(url, scratch: { directory })
                XCTAssertEqual(clip.frameCount, frames)
                let id = UUID()
                project.assets[id] = clip
                let regions = (0..<60).map { index in
                    TimelineRegion(asset: id, name: "Minute \(index + 1)", start: index * minute, source: index * minute..<(index + 1) * minute)
                }
                project.tracks.append(TimelineTrack(name: "Track \(track + 1)", regions: regions, format: .stereo))
            }
            let opened = opening.duration(to: .now)
            XCTAssertEqual(metrics.counts.sourceClones, 4)
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096))
            let cpuBefore = try usage(), ioBefore = try Self.ioUsage()
            let start = ContinuousClock.now
            let playback = try await TimelinePlaybackSource.prepare(project)
            let cursor = minute * 30
            buffer.frameLength = buffer.frameCapacity
            XCTAssertTrue(try playback.fill(buffer, within: cursor..<(cursor + 4096)))
            let ready = start.duration(to: .now)
            func verifySample(frame: Int, offset: Int) {
                for channel in 0..<2 {
                    let expected = (0..<4).reduce(Float(0)) { sum, track in
                        sum + Float(Self.fixtureSample(track: track, index: frame * 2 + channel)) / 32_768
                    }
                    XCTAssertEqual(buffer.floatChannelData![channel][offset], expected, accuracy: 0.000001)
                }
            }
            verifySample(frame: cursor, offset: 0)
            let feedStart = ContinuousClock.now
            var overBudget = 0, blocks = 0
            var slowest = Duration.zero
            for offset in stride(from: 0, to: frames, by: 4096) {
                let n = min(4096, frames - offset)
                buffer.frameLength = UInt32(n)
                let began = ContinuousClock.now
                guard try playback.fill(buffer, within: offset..<(offset + n)) else { throw AudioEditError.unreadableAudio }
                let elapsed = began.duration(to: .now)
                slowest = max(slowest, elapsed)
                if elapsed > .seconds(Double(n) / Double(rate)) { overBudget += 1 }
                if offset == 0 || offset + n == frames { verifySample(frame: offset + n - 1, offset: n - 1) }
                blocks += 1
            }
            let elapsed = feedStart.duration(to: .now)
            let cpuAfter = try usage(), ioAfter = try Self.ioUsage()
            XCTAssertEqual(metrics.counts.scratchPCMBytes, 0)
            print("Four independent hours: 48 kHz PCM16 stereo, four 691200000-byte payloads. Fixture generation", generated, "opening four packed snapshots", opened)
            print("First block at minute 30", ready, "full feed", elapsed, "blocks", blocks, "over audio duration", overBudget, "slowest", slowest)
            print("Playback CPU seconds", cpuSeconds(cpuAfter) - cpuSeconds(cpuBefore), "footprint before", ioBefore.ri_phys_footprint,
                  "after", ioAfter.ri_phys_footprint, "process lifetime peak footprint", ioAfter.ri_lifetime_max_phys_footprint,
                  "peak resident bytes", cpuAfter.ru_maxrss)
            print("Playback filesystem logical writes", ioAfter.ri_logical_writes - ioBefore.ri_logical_writes,
                  "disk I/O bytes written", ioAfter.ri_diskio_byteswritten - ioBefore.ri_diskio_byteswritten,
                  "disk I/O bytes read", ioAfter.ri_diskio_bytesread - ioBefore.ri_diskio_bytesread,
                  "scratch PCM bytes", metrics.counts.scratchPCMBytes, "source clones", metrics.counts.sourceClones)
        }
    }

    private func mountedRAMVolumes() throws -> Set<String> {
        let pipe = Pipe()
        let command = Process()
        command.executableURL = URL(filePath: "/usr/bin/hdiutil")
        command.arguments = ["info", "-plist"]
        command.standardOutput = pipe
        try command.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        command.waitUntilExit()
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        guard command.terminationStatus == 0, let images = plist?["images"] as? [[String: Any]] else { throw CocoaError(.fileReadUnknown) }
        var mounts = Set<String>()
        for image in images where (image["image-path"] as? String)?.hasPrefix("ram://") == true {
            for entity in image["system-entities"] as? [[String: Any]] ?? [] {
                if let path = entity["mount-point"] as? String { mounts.insert(URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path) }
            }
        }
        return mounts
    }

    static func fixtureSample(track: Int, index: Int) -> Int16 {
        // SplitMix64's permutation; each track takes a distinct 2^40-sample range.
        var x = ((UInt64(track) << 40) + UInt64(index) + 1) &* 0x9e3779b97f4a7c15
        x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
        return Int16(bitPattern: UInt16(truncatingIfNeeded: (x ^ (x >> 31)) >> 48)) / 8
    }

    /// Exercise real random-access PCM beyond the 32-bit byte boundary.
    /// Targets include media verification and a project reopen, and deliberately
    /// exclude fixture creation. Run on local APFS with the performance plan.
    func testSevenHourPortableProject() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        try XCTSkipUnless((storage.volumeAvailableCapacityForImportantUsage ?? 0) > 24_000_000_000, "Needs 24 GB of temporary space")
        let file = directory.appending(path: "audit-demo.caf")
        let rate = 48_000, frames = 7 * 3600 * rate
        try writeFixture(file, track: 5, frames: frames, rate: rate, type: kAudioFileCAFType)
        let base = try Self.ioUsage().ri_phys_footprint
        var peak = base
        func measureFootprint() throws { peak = max(peak, try Self.ioUsage().ri_phys_footprint) }
        let id = UUID()
        var start = ContinuousClock.now
        let sound = try AudioFiles.read(file)
        let opened = start.duration(to: .now)
        XCTAssertEqual(sound.frameCount, frames)
        try measureFootprint()
        var seeks = [Duration]()
        for index in 0..<1000 {
            let offset = index == 0 ? frames - 512 : (index * 19_989_983) % (frames - 512)
            let clock = ContinuousClock.now
            let values = sound.interleaved(offset..<(offset + 512))
            seeks.append(clock.duration(to: .now))
            for word in [0, 1, 1022, 1023] {
                XCTAssertEqual(values[word], Double(Self.fixtureSample(track: 5, index: offset * 2 + word)) / 32_768)
            }
            if index.isMultiple(of: 25) { try measureFootprint() }
        }
        seeks.sort()
        let region = TimelineRegion(asset: id, name: "Recording", start: 0, source: 0..<frames)
        let track = TimelineTrack(name: "Stereo", regions: [region], format: .stereo)
        var project = TimelineProject(sampleRate: Double(rate), tracks: [track], assets: [id: sound])
        // Keep all versions alive, as in an actual undo stack.
        var history = [AudioClip]()
        var edit = sound
        var times = [Duration]()
        let empty = try AudioClip.silence(frames: 0, sampleRate: Double(rate), channels: 2)
        for index in 1...100 {
            let at = frames - index * 8_000_000
            let clock = ContinuousClock.now
            edit = try edit.replacing(at..<(at + rate), with: empty)
            history.append(edit)
            times.append(clock.duration(to: .now))
        }
        try measureFootprint()
        XCTAssertEqual(history.last?.frameCount, frames - rate * 100)
        let package = directory.appending(path: "Interview.auditproject")
        start = .now
        let initial = try TimelineArchive.write(project, to: package)
        let saved = start.duration(to: .now)
        XCTAssertEqual(initial.encodedBytes, Int64(frames * 4))
        try measureFootprint()
        project.tracks[0].regions[0].source = rate..<frames
        start = .now
        let second = try TimelineArchive.write(project, to: package)
        let updated = start.duration(to: .now)
        XCTAssertEqual(second.encodedBytes, 0)
        start = .now
        let reopened = try TimelineArchive.read(from: package)
        let loaded = start.duration(to: .now)
        let commands = try await Self.editorLatency(sound)
        try measureFootprint()
        XCTAssertEqual(reopened.duration, frames - rate)
        XCTAssertEqual(reopened.assets[id]?.interleaved((frames - 2)..<frames), sound.interleaved((frames - 2)..<frames))
        times.sort()
        let memory = peak - base
        // The kernel high-water mark also catches short-lived allocations
        // inside the encoder that the phase samples below can miss.
        let highWater = try Self.ioUsage().ri_lifetime_max_phys_footprint
        print("Editor seek p95", commands.seek, "delete p95", commands.cut, "peak footprint bytes", highWater)
        XCTAssertLessThan(commands.seek, .milliseconds(16))
        XCTAssertLessThan(commands.cut, .milliseconds(16))
        print("Seven hours, PCM16 stereo, 48 kHz. Open", opened, "seek p95", seeks[949], "p99", seeks[989],
              "edit p95", times[94], "save", saved, "resave", updated, "reopen", loaded,
              "sampled footprint growth", memory, "peak resident bytes", try usage().ru_maxrss)
        XCTAssertLessThan(opened, .seconds(5))
        XCTAssertLessThan(seeks[949], .milliseconds(10))
        XCTAssertLessThan(times[94], .milliseconds(5))
        XCTAssertLessThan(saved, .seconds(90))
        XCTAssertLessThan(updated, .seconds(5))
        XCTAssertLessThan(loaded, .seconds(5))
        XCTAssertLessThan(memory, 512 * 1024 * 1024)
    }

    /// Exercise the same synchronous command dispatch as the waveform editor.
    /// Keep all native undo groups alive through the edits. Background work,
    /// drawing and output latency are intentionally outside these intervals.
    @MainActor private static func editorLatency(_ sound: AudioClip) throws -> (seek: Duration, cut: Duration) {
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: "closeGapAfterDelete")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: sound, displayName: "audit-demo.caf", speech: speech,
                                   defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo
        var seeks = [Duration](), cuts = [Duration]()
        let rate = Int(sound.sampleRate)
        editor.setVisibleRange(0..<(rate * 10))
        for pass in 1...100 {
            let frame = sound.frameCount - pass * 8_000_000
            let seek = ContinuousClock.now
            editor.seek(to: frame)
            seeks.append(seek.duration(to: .now))
            XCTAssertEqual(editor.position, frame)
            editor.select(frame..<(frame + rate))
            let cut = ContinuousClock.now
            undo.beginUndoGrouping()
            editor.perform(.deleteSelection)
            undo.endUndoGrouping()
            cuts.append(cut.duration(to: .now))
            XCTAssertEqual(editor.clip.frameCount, sound.frameCount - pass * rate)
            XCTAssertEqual(editor.selection, frame..<frame)
        }
        for _ in 1...100 { undo.undo() }
        XCTAssertEqual(editor.clip.sampleIdentity, sound.sampleIdentity)
        return (seeks.sorted()[94], cuts.sorted()[94])
    }

    func writeFixture(_ url: URL, track: Int, frames: Int, rate: Int, type: AudioFileTypeID = kAudioFileWAVEType) throws {
        func check(_ status: OSStatus) throws {
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        var format = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsPacked | kAudioFormatFlagIsSignedInteger,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                 mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var opened: AudioFileID?
        try check(AudioFileCreateWithURL(url as CFURL, type, &format, [], &opened))
        let file = try XCTUnwrap(opened)
        defer { if opened != nil { AudioFileClose(file) } }
        let block = 65_536
        var values = [Int16](repeating: 0, count: block * 2)
        for start in stride(from: 0, to: frames, by: block) {
            try Task.checkCancellation()
            let count = min(block, frames - start) * 2
            try values.withUnsafeMutableBufferPointer { buffer in
                for i in 0..<count { buffer[i] = Self.fixtureSample(track: track, index: start * 2 + i).littleEndian }
                var bytes = UInt32(count * 2)
                try check(AudioFileWriteBytes(file, false, Int64(start * 4), &bytes, buffer.baseAddress!))
                guard bytes == UInt32(count * 2) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        let status = AudioFileClose(file)
        opened = nil
        try check(status)
    }

    static func ioUsage() throws -> rusage_info_v4 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { throw POSIXError(.EIO) }
        return info
    }

    private func usage() throws -> rusage {
        var info = rusage()
        guard getrusage(RUSAGE_SELF, &info) == 0 else { throw POSIXError(.EIO) }
        return info
    }

    private func cpuSeconds(_ info: rusage) -> Double {
        Double(info.ru_utime.tv_sec + info.ru_stime.tv_sec)
            + Double(info.ru_utime.tv_usec + info.ru_stime.tv_usec) / 1_000_000
    }
}

extension AudioPerformanceBenchmarks {
    /// Exercise the first block after each seek. Four independent PCM streams
    /// are cut into half-second clips, permuted without repetition, and one
    /// passes through a real worker with a known 317-frame processing delay.
    /// This measures time to correct samples in memory, before device I/O.
    func testRepeatedSeeksAcrossDistinctEditedSources() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let insert = try await TestVST.latency.insert()
        let rate = 48_000, segment = rate / 2, pieces = 240, block = 512
        let frames = pieces * segment
        // 37 is coprime to 240. Each lane uses a different offset.
        @Sendable func sourceFrame(_ frame: Int, track: Int) -> Int {
            let piece = (frame / segment * 37 + 13 * track) % pieces
            return piece * segment + frame % segment
        }
        var project = TimelineProject(sampleRate: Double(rate))
        for lane in 0..<4 {
            let url = directory.appending(path: "Take-\(lane).wav")
            try writeFixture(url, track: lane, frames: frames, rate: rate)
            let id = UUID()
            project.assets[id] = try LinearPCM.read(url, scratch: { directory })
            let regions = (0..<pieces).map { index in
                let start = index * segment
                let input = sourceFrame(start, track: lane)
                return TimelineRegion(asset: id, name: "Part \(index)", start: start, source: input..<(input + segment))
            }
            var track = TimelineTrack(name: "Take \(lane)", regions: regions, format: .stereo)
            if lane == 0 { track.inserts = [insert] }
            project.tracks.append(track)
        }
        let metrics = AudioWorkMetrics()
        try await AudioWorkMetrics.$current.withValue(metrics) {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)))
            buffer.frameLength = buffer.frameCapacity
            let before = try Self.ioUsage()
            let start = ContinuousClock.now
            let source = try await TimelinePlaybackSource.prepare(project)
            guard try source.fill(buffer, within: 0..<block) else { throw AudioEditError.unreadableAudio }
            let first = start.duration(to: .now)
            var seeks = [Duration]()
            let deadline = Duration.seconds(Double(block) / Double(rate))
            for i in 0..<1000 {
                // Alternate between crossing joins and sample-accurate random seeks.
                let join = (1 + (i * 47) % (pieces - 1)) * segment
                let offset = i.isMultiple(of: 2) ? join - block / 2 : (i * 730_387) % (frames - block)
                let began = ContinuousClock.now
                guard try source.fill(buffer, within: offset..<(offset + block)) else { throw AudioEditError.unreadableAudio }
                seeks.append(began.duration(to: .now))
                // Verification lies outside the timed section. Include the
                // last frame on either side of a cut and both output channels.
                for sample in [0, block / 2 - 1, block / 2, block - 1] {
                    for channel in 0..<2 {
                        var reference: Float = 0
                        for lane in 0..<4 {
                            let index = sourceFrame(offset + sample, track: lane) * 2 + channel
                            reference += Float(Self.fixtureSample(track: lane, index: index)) / 32_768
                        }
                        let value = buffer.floatChannelData![channel][sample]
                        guard abs(value - reference) < 0.000001 else {
                            XCTFail("Wrong sample at frame \(offset + sample), channel \(channel)")
                            return
                        }
                    }
                }
            }
            let after = try Self.ioUsage()
            seeks.sort()
            print("960 clips, 1000 seeks. Cold preparation and first PCM", first,
                  "512-frame seek p95", seeks[949], "p99", seeks[989], "maximum", seeks[999],
                  "over audio duration", seeks.filter { $0 > deadline }.count)
            print("Footprint before", before.ri_phys_footprint, "after", after.ri_phys_footprint,
                  "scratch PCM bytes", metrics.counts.scratchPCMBytes)
        }
    }
}
