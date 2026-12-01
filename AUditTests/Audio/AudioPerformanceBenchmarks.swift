import AVFAudio
import AudioToolbox
import Darwin
import Foundation
import XCTest
@testable import AUdit

/// Run explicitly in an optimised background test host. The entire hour contains real samples.
/// The standard workload reuses media. The independent-source workload writes fixtures to a RAM disk.
final class AudioPerformanceBenchmarks: XCTestCase {
    func testDenseOneHourEditingSession() async throws {
        // Gate the dense one-hour session on the performance plan so the ordinary test run avoids its large
        // disk and processing workload.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AUDIT_RUN_AUDIO_BENCHMARK"] == "1", "Run the AUdit Performance test plan.")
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
            let ioBefore = try ioUsage()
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
            let ioAfter = try ioUsage()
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

    /// Opt in with the mount point of an APFS RAM disk holding at least 2.8 GB.
    /// The four hour-long PCM16 files use separate counter ranges and no repeated source regions.
    func testFourDistinctHourLongStereoSources() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["AUDIT_RUN_AUDIO_BENCHMARK"] == "1", "Run the AUdit Performance test plan.")
        guard let path = environment["AUDIT_BENCHMARK_RAM_VOLUME"], !path.isEmpty else {
            throw XCTSkip("Set AUDIT_BENCHMARK_RAM_VOLUME to run the independent-source workload.")
        }
        let volume = URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL
        // Confirm the configured mount is a RAM disk before generating four independent hour-long files. The
        // benchmark's storage assumptions depend on this volume.
        let images = try mountedRAMVolumes()
        guard images.contains(volume.path) else {
            XCTFail("AUDIT_BENCHMARK_RAM_VOLUME must name the mount point of a RAM disk.")
            return
        }
        let capabilities = try volume.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeSupportsFileCloningKey])
        guard capabilities.volumeSupportsFileCloning == true else {
            XCTFail("Format the benchmark RAM disk as APFS to allow immutable file clones.")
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
        for (track, url) in files.enumerated() { try writeHour(url, track: track, frames: frames, rate: rate) }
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
            let cpuBefore = try usage(), ioBefore = try ioUsage()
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
            let cpuAfter = try usage(), ioAfter = try ioUsage()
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

    private static func fixtureSample(track: Int, index: Int) -> Int16 {
        // SplitMix64's permutation; each track takes a distinct 2^40-sample range.
        var x = ((UInt64(track) << 40) + UInt64(index) + 1) &* 0x9e3779b97f4a7c15
        x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
        return Int16(bitPattern: UInt16(truncatingIfNeeded: (x ^ (x >> 31)) >> 48)) / 8
    }

    private func writeHour(_ url: URL, track: Int, frames: Int, rate: Int) throws {
        func check(_ status: OSStatus) throws {
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        var format = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsPacked | kAudioFormatFlagIsSignedInteger,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                 mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var opened: AudioFileID?
        try check(AudioFileCreateWithURL(url as CFURL, kAudioFileWAVEType, &format, [], &opened))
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

    private func ioUsage() throws -> rusage_info_v4 {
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
