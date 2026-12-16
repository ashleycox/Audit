import AppKit
import AVFAudio
import AudioToolbox
import SwiftUI
import XCTest
@testable import AUdit

/// Production operations with generated sources, a synthetic playback clock
/// and a private preferences domain. Only the performance plan runs these.
extension AudioPerformanceBenchmarks {
    private static let rate = 48_000
    private static let laneCount = 200
    private static let clipsPerLane = 32
    private static let meterFrames = rate / 20

    /// The stereo channels and the level of each successive meter bin differ.
    /// Dyadic samples make the expected sum of all 200 lanes exact in Float.
    private static func largeProject() throws -> TimelineProject {
        let frames = meterFrames * 5
        let left = (0..<frames).map { Float(1 + $0 / meterFrames) / 4096 }
        let clip = try AudioClip(samples: [left, left.map { -$0 / 2 }], sampleRate: Double(rate))
        let id = UUID()
        let tracks = (1...laneCount).map { number in
            let clips = (0..<clipsPerLane).map { index in
                TimelineRegion(asset: id, name: "Part \(index + 1)", start: index * frames, source: 0..<frames)
            }
            return TimelineTrack(name: "Track \(number)", regions: clips, format: .stereo)
        }
        return TimelineProject(sampleRate: Double(rate), tracks: tracks, assets: [id: clip])
    }

    private static func report(_ label: String, _ times: [Duration]) {
        let ordered = times.sorted()
        func rank(_ percentile: Int) -> Duration {
            ordered[(ordered.count * percentile - 1) / 100]
        }
        print(label, "count", times.count, "median", rank(50), "p95", rank(95), "maximum", rank(100))
    }

    /// Measure document reads separately from the main actor's work attaching
    /// the session. Index the entire clip list before closing so stale browser
    /// snapshots cannot hide behind a small, unopened project.
    func testRepeatedLargeProjectOpenClose() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let package = directory.appending(path: "audit-demo.auditproject")
        let project = try Self.largeProject()
        let started = ContinuousClock.now
        let writes = try TimelineArchive.write(project, to: package)
        print("200 tracks, 6,400 clips. First save", started.duration(to: .now), "encoded bytes", writes.encodedBytes)
        // Generated media uses the editor's Float64 sample store. All
        // 6,400 regions must share just one copy of this stereo payload.
        XCTAssertEqual(writes.encodedBytes, Int64(Self.meterFrames * 5 * 2 * MemoryLayout<Double>.stride))
        let metrics = AudioWorkMetrics()
        try await AudioWorkMetrics.$current.withValue(metrics) {
            // One warmup cycle pays for class registration and allocator pools.
            _ = try await Self.openAndClose(package)
            let initial = try Self.ioUsage()
            var peak = initial.ri_phys_footprint
            var opened = [Duration](), indexed = [Duration](), closed = [Duration]()
            for _ in 0..<20 {
                try Task.checkCancellation()
                let cycle = try await Self.openAndClose(package)
                opened.append(cycle.read)
                indexed.append(cycle.index)
                closed.append(cycle.close)
                peak = max(peak, try Self.ioUsage().ri_phys_footprint)
            }
            let end = try Self.ioUsage()
            Self.report("Read project", opened)
            Self.report("Attach and index", indexed)
            Self.report("Close", closed)
            print("Footprint bytes before", initial.ri_phys_footprint, "after", end.ri_phys_footprint,
                  "maximum after close", peak, "scratch PCM bytes", metrics.counts.scratchPCMBytes,
                  "logical writes", end.ri_logical_writes - initial.ri_logical_writes)
            XCTAssertLessThan(peak - initial.ri_phys_footprint, 64 * 1_048_576)
            XCTAssertEqual(metrics.counts.scratchPCMBytes, 0)
        }
    }

    /// Keep file I/O off the main actor. The document and session must both
    /// be released after each cycle, even if the process retains heap pages.
    @concurrent private static func openDocument(_ url: URL) async throws -> sending TimelineDocument {
        let document = TimelineDocument()
        try autoreleasepool { try document.read(from: url, ofType: SoundDocument.projectType) }
        return document
    }

    @MainActor private static func openAndClose(_ package: URL) async throws -> (read: Duration, index: Duration, close: Duration) {
        weak var previous: TimelineDocument?
        weak var previousSession: TimelineSession?
        let result: (Duration, Duration, Duration)
        do {
            let start = ContinuousClock.now
            let document = try await openDocument(package)
            let elapsed = start.duration(to: .now)
            previous = document
            result = try autoreleasepool {
                let suite = UUID().uuidString
                let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
                let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
                previousSession = session
                let attach = ContinuousClock.now
                document.attach(session)
                let rows = session.browserEntries
                let index = attach.duration(to: .now)
                XCTAssertEqual(rows.count, laneCount * clipsPerLane)
                XCTAssertEqual(session.duration, clipsPerLane * meterFrames * 5)
                let last = try XCTUnwrap(rows.last)
                XCTAssertEqual(session.browserEntry(last.id), last)
                XCTAssertTrue(session.project.missingMedia.isEmpty)
                XCTAssertEqual(session.project.assets.values.first?.interleaved(0..<1), [1.0 / 4096, -1.0 / 8192])
                let close = ContinuousClock.now
                document.close()
                return (elapsed, index, close.duration(to: .now))
            }
        }
        XCTAssertNil(previous)
        XCTAssertNil(previousSession)
        return result
    }

    /// Hold 1,000 actual AppKit undo groups and the history browser's audio
    /// snapshots simultaneously. Reversing the order of cuts preserves each
    /// target's original frame coordinates and creates a fragmented clip.
    @MainActor func testLongUndoHistoryAndRelease() throws {
        let defaultsID = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsID))
        defer { defaults.removePersistentDomain(forName: defaultsID) }
        defaults.set(true, forKey: "closeGapAfterDelete")
        let values = (0..<48_000).map { Float($0 % 2048) / 4096 }
        let second = try AudioClip(samples: [values, values.map { -$0 }], sampleRate: Double(Self.rate))
        let sound = try AudioClip.joining(Array(repeating: second, count: 120), sampleRate: second.sampleRate, channels: 2)
        let before = try Self.ioUsage().ri_phys_footprint
        let metrics = AudioWorkMetrics()
        weak var previous: EditorSession?
        weak var previousHistory: DocumentUndoHistory?
        weak var previousManager: UndoManager?
        let peak = try AudioWorkMetrics.$current.withValue(metrics) {
            try autoreleasepool {
                let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
                let editor = EditorSession(clip: sound, displayName: "audit-demo.wav", speech: speech,
                                           defaults: defaults, audio: SilentPlayback())
                previous = editor
                let history = DocumentUndoHistory()
                let undo = UndoManager()
                previousHistory = history
                previousManager = undo
                undo.groupsByEvent = false
                defer { undo.removeAllActions(); editor.close() }
                editor.undoManager = undo
                editor.undoHistory = history
                history.connect(to: undo, initiallySaved: true, snapshot: { [weak editor] in
                    editor.map { .waveform($0.clip, position: $0.position, selection: $0.selection) }
                }, allowsRestore: { true })
                let first = try XCTUnwrap(history.currentID)
                var edits = [Duration](), undos = [Duration](), redos = [Duration]()
                let step = 4_801, count = 1_000, length = 480
                for pass in 1...count {
                    let frame = sound.frameCount - pass * step
                    editor.select(frame..<(frame + length))
                    let start = ContinuousClock.now
                    undo.beginUndoGrouping()
                    editor.perform(.deleteSelection)
                    undo.endUndoGrouping()
                    edits.append(start.duration(to: .now))
                    XCTAssertEqual(editor.selection, frame..<frame)
                    XCTAssertEqual(editor.clip.frameCount, sound.frameCount - pass * length)
                    XCTAssertEqual(editor.clip.interleaved(frame..<(frame + 1)), sound.interleaved((frame + length)..<(frame + length + 1)))
                }
                let last = try XCTUnwrap(history.currentID)
                let edited = editor.clip.sampleIdentity
                XCTAssertEqual(history.entries.count, count + 1)
                var peak = try Self.ioUsage().ri_phys_footprint
                for _ in 0..<count {
                    let start = ContinuousClock.now
                    editor.perform(.undo)
                    undos.append(start.duration(to: .now))
                }
                XCTAssertEqual(history.currentID, first)
                XCTAssertEqual(editor.clip.sampleIdentity, sound.sampleIdentity)
                peak = max(peak, try Self.ioUsage().ri_phys_footprint)
                for _ in 0..<count {
                    let start = ContinuousClock.now
                    editor.perform(.redo)
                    redos.append(start.duration(to: .now))
                }
                XCTAssertEqual(history.currentID, last)
                XCTAssertEqual(editor.clip.sampleIdentity, edited)
                Self.report("Cut", edits)
                Self.report("Undo", undos)
                Self.report("Redo", redos)
                return max(peak, try Self.ioUsage().ri_phys_footprint)
            }
        }
        XCTAssertNil(previous)
        XCTAssertNil(previousHistory)
        XCTAssertNil(previousManager)
        let after = try Self.ioUsage().ri_phys_footprint
        print("Undo footprint bytes before", before, "high", peak, "after close", after)
        XCTAssertEqual(metrics.counts.scratchPCMBytes, 0)
        XCTAssertLessThan(peak, before + 192 * 1_048_576)
    }
}

extension AudioPerformanceBenchmarks {
    /// Measure continuously advancing audio and the real SwiftUI mixer in
    /// separate intervals. The synthetic transport supplies the audible frame
    /// directly, so device latency and scheduler timing never enter the sample.
    func testLargeMixerDuringPlayback() async throws {
        let project = try Self.largeProject()
        let start = ContinuousClock.now
        let playback = try await TimelinePlaybackSource.prepare(project)
        print("Prepare 200 simultaneous tracks", start.duration(to: .now))
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: project.sampleRate, channels: 2))
        let block = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(Self.meterFrames)))
        block.frameLength = block.frameCapacity
        let planes = try XCTUnwrap(block.floatChannelData)
        var feed = [Duration](), levels = [TimelineMeterLevels]()
        for index in 0..<100 {
            let offset = index * Self.meterFrames
            let clock = ContinuousClock.now
            guard try playback.fill(block, within: offset..<(offset + Self.meterFrames)) else {
                throw AudioEditError.unreadableAudio
            }
            feed.append(clock.duration(to: .now))
            let level = Float(1 + index % 5) / 4096
            let sum = Float(Self.laneCount) * level
            XCTAssertEqual(planes[0][0], sum)
            XCTAssertEqual(planes[1][Self.meterFrames - 1], -sum / 2)
            let reading = playback.cachedLevels(at: offset)
            XCTAssertEqual(reading.master, [sum, sum / 2])
            XCTAssertEqual(reading.tracks.count, Self.laneCount)
            XCTAssertTrue(reading.tracks.values.allSatisfy { $0 == level })
            levels.append(reading)
        }
        Self.report("Feed 50 ms of 200-track playback", feed)
        try await Self.drawMixer(project, readings: levels)
    }

    @MainActor private static func drawMixer(_ project: TimelineProject, readings: [TimelineMeterLevels]) throws {
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        defer { session.close() }
        session.load(project)
        session.playing = true
        session.status = "Playing"
        let base = try ioUsage().ri_phys_footprint
        let clock = ContinuousClock.now
        let view = MixerView(session: session).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view, sizing: []))
        window.identifier = .init("AUdit.Surface.Mixer")
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 910, height: 460))
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        print("Open and draw mixer", clock.duration(to: .now))
        var ticks = [Duration](), layout = [Duration]()
        for (index, reading) in readings.enumerated() {
            try Task.checkCancellation()
            // Drain AppKit's temporary objects between draws, as the run loop
            // would do when handling real input. Keep the same focus and window.
            autoreleasepool {
                let frame = index * meterFrames
                let tick = ContinuousClock.now
                session.refreshPlayback(at: frame, levels: reading, profiles: .init(), time: Double(index) / 20)
                ticks.append(tick.duration(to: .now))
                // Force layout without software-compositing every offscreen
                // layer into a bitmap on every tick. A visible window normally
                // leaves compositing of its visible content to the window server.
                let update = ContinuousClock.now
                content.layoutSubtreeIfNeeded()
                layout.append(update.duration(to: .now))
                XCTAssertEqual(session.position, frame)
                XCTAssertEqual(session.masterLevels, reading.master)
                XCTAssertEqual(session.playbackPeakHold.tracks.count, laneCount)
            }
        }
        Self.report("Publish meters and playhead", ticks)
        Self.report("Layout mixer", layout)
        let redraw = ContinuousClock.now
        content.cacheDisplay(in: content.bounds, to: bitmap)
        print("Final offscreen draw", redraw.duration(to: .now))
        print("Mixer footprint bytes before", base, "after", try ioUsage().ri_phys_footprint)
        XCTAssertFalse(window.isVisible)
    }

    /// Use distinct samples throughout two hours. Panning across a repeated
    /// one-minute loop would keep the entire source hot even in a small cache.
    func testMultiHourWaveformZoomAndScroll() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "audit-demo.caf")
        let frames = Self.rate * 7_200
        try writeFixture(file, track: 7, frames: frames, rate: Self.rate, type: kAudioFileCAFType)
        let clip = try AudioFiles.read(file)
        let cache = WaveformPeakCache()
        let start = ContinuousClock.now
        let overview = try await cache.peaks(clip: clip, range: 0..<frames, width: 1440)
        print("Two-hour waveform overview", start.duration(to: .now))
        XCTAssertEqual(overview.channels.map(\.count), [1440, 1440])
        let initial = await cache.builtTiles
        var zoom = [Duration](), scroll = [Duration]()
        let metrics = AudioWorkMetrics()
        try await AudioWorkMetrics.$current.withValue(metrics) {
            for index in 0..<20 {
                let width = 1440
                // The changing zoom centres and widths prevent full-request
                // cache hits. Check the pixel at the centre against source PCM.
                let bin = 60_000 + index * 3_000
                let centre = frames / 2 + index * 37
                let range = (centre - bin * width / 2)..<(centre + bin * width / 2)
                let clock = ContinuousClock.now
                let peaks = try await cache.peaks(clip: clip, range: range, width: width)
                zoom.append(clock.duration(to: .now))
                for channel in 0..<2 {
                    let samples = clip.samples(channel: channel, in: centre..<(centre + bin))
                    XCTAssertEqual(peaks.channels[channel][width / 2].low, samples.min())
                    XCTAssertEqual(peaks.channels[channel][width / 2].high, samples.max())
                }
            }
            // Each broad zoom can introduce two partial edge tiles. All
            // interior tiles are already covered by the initial overview.
            let afterZoom = await cache.builtTiles
            XCTAssertLessThanOrEqual(afterZoom - initial, zoom.count * 2)
            for index in 0..<100 {
                let start = frames / 2 + index * 12_001
                let range = start..<(start + 480_000)
                let clock = ContinuousClock.now
                let peaks = try await cache.peaks(clip: clip, range: range, width: 1600)
                scroll.append(clock.duration(to: .now))
                for channel in 0..<2 {
                    let samples = clip.samples(channel: channel, in: start..<(start + 300))
                    XCTAssertEqual(peaks.channels[channel][0].low, samples.min())
                    XCTAssertEqual(peaks.channels[channel][0].high, samples.max())
                }
            }
        }
        let usage = await cache.usage
        Self.report("Zoom, 30 to 58.5 minutes", zoom)
        Self.report("Scroll ten-second window", scroll)
        print("Built waveform tiles at overview", initial, "after navigation", await cache.builtTiles,
              "cache bytes", usage.bytes, "limit", usage.limit)
        XCTAssertLessThanOrEqual(usage.bytes, usage.limit)
        XCTAssertEqual(metrics.counts.scratchPCMBytes, 0)
    }
}
