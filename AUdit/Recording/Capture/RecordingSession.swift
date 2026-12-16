import AVFoundation
import Foundation

struct ArmedInput: Codable, Sendable {
    let track: UUID
    var route: RecordingRoute
    var name: String?
    // An optional spoken label preserves the original project number
    // even when only the second of two same-named tracks is armed. The
    // editable name still determines filenames and restored track names.
    var numberedName: String?
    var displayName: String? { numberedName ?? name }
    var sourceName: String?
    var monitors = false
    var gainDB = 0.0
    var pan = 0.0
    var stereoPanning: Bool?
    var depth: Double?
    var format: TrackFormat?
    var inserts: [PluginInsert] = []
}

struct MonitorMix: Sendable {
    var sampleRate: Double?
    var gainDB = 0.0
    var inserts: [PluginInsert] = []
    var backing: AudioClip?
    var backingSource: MonitorAudioSource?
    var start = 0
}

struct CapturedTrack: Sendable {
    let track: UUID
    let audio: AudioClip
    let inserts: [PluginInsert]
    var advanceFrames = 0

    func alignedAtPunchIn() throws -> AudioClip {
        if advanceFrames >= 0 {
            guard advanceFrames < audio.frameCount else { throw TimelineFailure.invalid("The input timing correction is longer than the take. The raw take is available in Recorded Takes.") }
            return audio.sliced(advanceFrames..<audio.frameCount)
        }
        let lead = try AudioClip.silence(frames: -advanceFrames, sampleRate: audio.sampleRate, channels: audio.channelCount)
        return try lead.replacing(lead.frameCount..<lead.frameCount, with: audio)
    }
}

struct CaptureResult: Sendable {
    let takes: [CapturedTrack]
    let warning: String?
    let recoveryFolder: URL
    let origin: Int?
    let masterInserts: [PluginInsert]
    var history: RecordingHistory?
}

actor RecordingSession {
    private struct WarningSource {
        let track: UUID
        let name: String
    }

    struct TakeManifest: Codable, Sendable {
        let sampleRate: Double
        let routes: [ArmedInput]
        let offsets: [Int]
        let startFrame: Int
        var timingCorrections: [Int]?
        var measuredStartFrame: Int?

        func channelRange(for index: Int, in audio: AudioClip) throws -> Range<Int> {
            guard offsets.indices.contains(index), routes.indices.contains(index) else {
                throw TimelineFailure.invalid("The take’s routing information is incomplete.")
            }
            let first = offsets[index], route = routes[index].route, width = route.channels
            guard width > 0, width <= audio.channelCount, first >= 0, first <= audio.channelCount - width,
                  route.firstChannel >= 0, route.firstChannel <= Int.max - width else {
                throw TimelineFailure.invalid("A saved route refers to channels that are missing from the raw take.")
            }
            return first..<(first + width)
        }

        func capturedTracks(from audio: AudioClip, inserts: [UUID: [PluginInsert]]) throws -> [CapturedTrack] {
            guard audio.frameCount > 0 else { throw TimelineFailure.invalid("The input returned no audio frames.") }
            guard audio.sampleRate == sampleRate, timingCorrections.map({ $0.count == routes.count }) ?? true else {
                throw TimelineFailure.invalid("The take’s routing information is incomplete.")
            }
            return try routes.enumerated().map { index, input in
                let range = try channelRange(for: index, in: audio)
                let track = try audio.selectingChannels(Array(range))
                return CapturedTrack(track: input.track, audio: track, inserts: inserts[input.track] ?? input.inserts,
                                     advanceFrames: timingCorrections?[index] ?? 0)
            }
        }
    }

    private(set) var dictationCaptionLocale: Locale?
    private(set) var dictationSoundConfidence = 0.6
    func prepareCaptions(locale: Locale?, minimumConfidence: Double) {
        dictationCaptionLocale = locale
        dictationSoundConfidence = minimumConfidence
    }

    private var captionFeed: RecordingCaptionFeed?
    private var cueHistory: RecordingHistoryLog?
    private var captionTrackID: UUID?
    private var captionLanguage: String?
    private var captionTask: Task<Void, Never>?
    private var inputSignals: [RecordingSignalWarnings] = []
    private var inputWarningSources: [Int: [WarningSource]] = [:]
    private var inputWarnings: [String: String] = [:]
    private var interruptionReported = false
    func markCaptionCue() {
        guard let recorder, recorder.frameCount > 0 else { return }
        (captionFeed?.history ?? cueHistory)?.cue("User cue", at: Int(recorder.frameCount) - 1)
    }

    func sourceSummary() -> String? {
        manifest?.routes.map(Self.captionSource).joined(separator: ", ")
    }

    func liveInputWarnings() -> [String] { Set(inputWarnings.values).sorted() }

    func liveCaptionText() -> String? {
        captionFeed.map { $0.history.source + "\n" + $0.text }
    }

    private func endCaptions() {
        captionFeed?.ended.store(true, ordering: .releasing)
        captionTask?.cancel()
        captionTask = nil
        captionFeed = nil
        cueHistory = nil
    }

    private var aggregate: CaptureAggregate?
    private var recorder: HardwareRecorder?
    private var pendingStart: UUID?
    private var monitor: InputMonitor?
    private var monitoredMaster: [PluginInsert] = []
    private var pipes: [MonitorPipe] = []
    private var measuredOrigin: Int?
    private var lastFrames: Int64 = 0
    private var lastProgress = ContinuousClock.now
    private var folder: URL?
    private var captureUse: TakeUse?
    private var keepHistory = true
    private var keepAnalysis = true
    private var maximumPeak: Float = 0
    private var overloadWarnings = 0
    private var finishing = false
    private var manifest: TakeManifest?
    private var readings = RecordingReadings()
    private var recordingStart = ContinuousClock.now
    private var diskCheck = ContinuousClock.now
    private var reserve: Int64 = 0
    private var fileChannels = 0

    func meterReadings() -> RecordingReadings? { readings }

    static func recoveryDirectory() throws -> URL {
        try WorkingFolders.takes()
    }

    func start(_ requested: [ArmedInput], projectRate: Double, at frame: Int, checking: Bool = false, mix: MonitorMix = MonitorMix(),
               maximumDuration: Double? = nil, cue: AudioClip? = nil, captionLocale: Locale? = nil, soundConfidence: Double = 0.6,
               captionTrack: UUID? = nil, standalone: Bool = false, warningOptions: RecordingWarningOptions = .init(),
               projectDomain: ProjectPreferences.Domain? = nil, takeFolder: Data? = nil,
               leadIn: RecordingLeadIn? = nil, cueStarted: RecordingLeadIn.CueStarted? = nil, armedPlan: CapturePlan? = nil,
               projectPlan: ProjectRecordingPlan? = nil) async throws {
        try Task.checkCancellation()
        let defaults = projectDomain?.open() ?? .standard
        let sources = try CaptureHardware.sources()
        try Task.checkCancellation()
        var inputs: [ArmedInput]
        var notices = [String]()
        if let projectPlan {
            inputs = try projectPlan.confirm(requested, defaults: defaults, available: sources)
            if projectPlan.skipsTracks {
                notices.append("Skipped unavailable inputs: " + projectPlan.unavailable.joined(separator: ", "))
            }
        } else {
            // Quick Recording and sound capture never drop an input.
            inputs = try EquipmentRole.inputs(requested, defaults: defaults, available: sources, maySkip: false).connected
        }
        var liveOutput: OutputRouting.Route?
        var backingOnly = false
        if inputs.contains(where: \.monitors) {
            do {
                liveOutput = try OutputRouting.liveRoute(defaults: defaults, devices: OutputRouting.devices(),
                    system: CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice))
            } catch {
                guard defaults.bool(forKey: "recordWithoutMonitor") else { throw error }
                for index in inputs.indices { inputs[index].monitors = false }
                backingOnly = true
                notices.append("Software monitoring is off. " + error.localizedDescription)
            }
        }
        if let armedPlan {
            try armedPlan.validate()
            guard standalone, inputs.count == 1, cue == nil, !checking else { throw AudioEditError.invalidParameter }
        }
        guard recorder == nil, pendingStart == nil, !finishing else { throw TimelineFailure.invalid("A recording is already in progress.") }
        guard !inputs.isEmpty, Set(inputs.map(\.track)).count == inputs.count, frame >= 0,
              projectRate.isFinite, (1...768_000).contains(projectRate) else {
            throw TimelineFailure.invalid("Choose a valid project rate and one input route per armed track.")
        }
        let request = UUID()
        pendingStart = request
        inputSignals = []
        inputWarningSources = [:]
        inputWarnings = [:]
        for (index, notice) in notices.enumerated() { inputWarnings["route.\(index)"] = notice }
        interruptionReported = false
        defer { if pendingStart == request { pendingStart = nil } }
        let needsInput = inputs.contains { if case .device = $0.route.source { true } else { false } }
        if needsInput {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            try Task.checkCancellation()
            guard allowed else {
                throw TimelineFailure.invalid("Allow microphone access for AUdit in System Settings to record hardware inputs.")
            }
        }
        try Task.checkCancellation()
        guard pendingStart == request else { throw CancellationError() }
        let hardware = try CaptureAggregate(routes: inputs.map(\.route), preferredRate: projectRate)
        let monitor = InputMonitor()
        var armedRecorder: HardwareRecorder?
        var newFolder: URL?
        var reservation: TakeUse?
        var stagedCaptions: RecordingCaptionFeed?
        var stagedCaptionTask: Task<Void, Never>?
        do {
            let bookmark = takeFolder ?? defaults.data(forKey: "takesFolder")
            let policy = TakeFilePolicy(defaults)
            let parent = checking ? nil : try WorkingFolders.takes(bookmark: bookmark, create: true)
            let offsets = try inputs.map { item in
                guard let base = hardware.offsets[item.route.source] else { throw TimelineFailure.invalid("A recording input disappeared.") }
                return base + item.route.firstChannel
            }
            // Standalone recordings use their own zero. Preserve the placement correction for
            // every project input in the manifest.
            let hardwareInputs = try CaptureHardware.hardwareInputs()
            let outputs = (try? OutputRouting.devices()) ?? []
            let system = (try? CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice)) ?? 0
            let corrections = inputs.map { input in
                guard !standalone else { return 0 }
                let path = InputCalibration.path(input.route, rate: projectRate, defaults: defaults,
                                                 inputs: hardwareInputs, outputs: outputs, system: system)
                return InputCalibration.correction(for: input.route, rate: projectRate, path: path, defaults: defaults,
                                                   inProject: projectDomain != nil).total
            }
            let savedInputs = inputs.map { input in
                var saved = input
                let fallback: String = switch input.route.source {
                case .system: "Mac audio"
                case .role: "Project input"
                case .application(let identifier), .device(let identifier): identifier
                }
                saved.sourceName = hardware.names[input.route.source] ?? fallback
                return saved
            }
            let manifest = TakeManifest(sampleRate: projectRate, routes: savedInputs, offsets: offsets, startFrame: frame, timingCorrections: corrections)
            if let parent {
                try WorkingFolders.checkSpace(parent, defaults: defaults)
                let folder = try policy.reserve(in: parent, tracks: savedInputs.map { $0.name ?? $0.sourceName ?? "Audio" })
                newFolder = folder
                reservation = TakeUse.claim(folder, exclusive: true)
                guard reservation != nil else { throw TimelineFailure.invalid("The take folder is in use.") }
                try JSONEncoder().encode(manifest).write(to: folder.appending(path: "Routes.json"), options: .atomic)
            }
            let destination = newFolder
            let hardwareRate = try CaptureHardware.rate(hardware.device)
            let channels = try CaptureHardware.channelCount(hardware.device)
            guard (1...768_000).contains(hardwareRate), (1...256).contains(channels),
                  zip(savedInputs, offsets).allSatisfy({ $0.1 >= 0 && $0.0.route.channels > 0 && $0.1 <= channels - $0.0.route.channels }) else {
                throw AudioEditError.invalidFormat
            }
            let latestDropout = max(1, Int((hardwareRate * 0.5).rounded(.down)))
            let earliestDropout = min(latestDropout, max(1, Int((hardwareRate * warningOptions.dropoutMinimumSeconds).rounded(.up))))
            let quietFrames = Int((hardwareRate * warningOptions.quietSeconds).rounded(.up))
            var warningSources: [Int: [WarningSource]] = [:]
            if warningOptions.enabled {
                for (input, offset) in zip(savedInputs, offsets) {
                    for index in 0..<input.route.channels {
                        warningSources[offset + index, default: []].append(.init(track: input.track, name: Self.signalSource(input, index: index)))
                    }
                }
            }
            let signals = warningSources.keys.sorted().map { channel in
                RecordingSignalWarnings(channel: channel, threshold: warningOptions.threshold, quietFrames: quietFrames,
                                        dropoutFrames: earliestDropout...latestDropout)
            }
            let profile = MeterProfile(.input, defaults)
            let pipes = zip(inputs, offsets).map { input, offset in
                let tap = profile.style == .peak ? nil : InputMeterTap(channels: input.route.channels, rate: hardwareRate, profile: profile)
                return MonitorPipe(track: input.track, first: offset, count: input.route.channels, monitored: input.monitors, meter: tap)
            }
            try await monitor.prepare(inputs, pipes: pipes, rate: hardwareRate, mix: mix, cue: cue, projectDomain: projectDomain, liveOutput: liveOutput, backingOnly: backingOnly)
            try Task.checkCancellation()
            guard pendingStart == request else { throw CancellationError() }
            let captions: RecordingCaptionFeed?
            var stagedHistory: RecordingHistoryLog?
            var stagedCaptionTrack: UUID?
            if captionLocale != nil, !checking {
                let index = inputs.firstIndex { $0.track == captionTrack } ?? 0
                let input = savedInputs[index]
                stagedCaptionTrack = input.track
                let source = Self.captionSource(input)
                captions = RecordingCaptionFeed(rate: hardwareRate, firstChannel: offsets[index], channelCount: input.route.channels, source: source,
                                                historySeconds: armedPlan?.historySeconds ?? 0)
                captions?.history.cue("Recording started", at: 0)
            } else { captions = nil }
            stagedCaptions = captions
            let capture = try HardwareRecorder(device: hardware.device, channels: channels,
                                               output: destination?.appending(path: "Take.caf"), pipes: pipes,
                                               maximumDuration: maximumDuration.map { $0 + Double(max(0, corrections.max() ?? 0)) / projectRate },
                                               waitsForCue: cue != nil, captions: captions, signals: signals, plan: armedPlan,
                                               triggerRoute: offsets[0]..<(offsets[0] + inputs[0].route.channels),
                                               splitFrames: checking ? nil : policy.frames(rate: hardwareRate, channels: channels))
            armedRecorder = capture
            if let captions, let captionLocale {
                stagedCaptionTask = Task { await captions.recognize(locale: captionLocale, soundConfidence: soundConfidence) }
            } else if !checking, let input = savedInputs.first, let offset = offsets.first {
                stagedHistory = RecordingHistoryLog(source: Self.captionSource(input), channels: offset..<(offset + input.route.channels),
                                                    rate: capture.sampleRate)
                stagedHistory?.cue("Recording started", at: 0)
            }
            var punch: UInt64?
            if cue != nil {
                let readyBy = ContinuousClock.now + .seconds(3)
                // Wait for a real input clock before scheduling a count-in. The gate starts
                // accepting samples at the punch date on that same host clock.
                while capture.latestHostTime == 0 {
                    try Task.checkCancellation()
                    guard pendingStart == request else { throw CancellationError() }
                    guard capture.status == noErr, ContinuousClock.now < readyBy else {
                        throw TimelineFailure.invalid("The input did not supply a working audio clock. The count-in was cancelled.")
                    }
                    try await Task.sleep(for: .milliseconds(10))
                }
                let times = try monitor.startCue()
                punch = times.punch
                capture.gate.open(at: times.punch)
                if let cueStarted, let leadIn {
                    await cueStarted(.init(audibleStart: times.audible, punch: times.punch, beats: leadIn.beats, bpm: leadIn.bpm))
                }
            } else {
                try monitor.start()
            }
            let deadline = (punch ?? AudioGetCurrentHostTime()) + AVAudioTime.hostTime(forSeconds: 3)
            while capture.receivedFrames == 0 {
                try Task.checkCancellation()
                guard pendingStart == request else { throw CancellationError() }
                let now = AudioGetCurrentHostTime(), inputTime = capture.latestHostTime
                let stalled = punch != nil && now > inputTime && AVAudioTime.seconds(forHostTime: now - inputTime) > 3
                guard capture.status == noErr, !stalled, !monitor.outputStopped, now < deadline else {
                    throw TimelineFailure.invalid(punch == nil ? "The input did not deliver audio before recording could begin."
                                                  : "The count-in lost its input or output before the take could begin.")
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            try Task.checkCancellation()
            guard pendingStart == request else { throw CancellationError() }
            captionFeed = captions
            cueHistory = stagedHistory
            for notice in notices {
                (captions?.history ?? stagedHistory)?.warning(.init(kind: .warning, range: 0..<1, text: notice,
                    source: "Recording setup", channelRange: 0..<1))
            }
            captionTask = stagedCaptionTask
            captionTrackID = stagedCaptionTrack
            captionLanguage = captions == nil ? nil : captionLocale?.identifier(.bcp47)
            self.monitoredMaster = mix.inserts
            self.pipes = pipes
            self.inputSignals = signals
            self.inputWarningSources = warningSources
            self.monitor = monitor
            self.measuredOrigin = nil
            self.lastFrames = 0
            self.lastProgress = .now
            self.aggregate = hardware
            self.folder = destination
            self.captureUse = reservation
            keepAnalysis = WorkPrivacy.enabled(WorkPrivacy.analysis, in: defaults)
            keepHistory = defaults.object(forKey: "keepRecordingHistory") as? Bool ?? true
            maximumPeak = 0
            overloadWarnings = 0
            self.manifest = manifest
            self.recorder = capture
            readings = RecordingReadings(profile: profile)
            readings.lines = zip(savedInputs, corrections).map { input, adjustment in
                Self.captionSource(input) + " · \(adjustment) frames"
            }
            readings.lines.append("\(hardwareRate.formatted()) Hz input · \(projectRate.formatted()) Hz destination")
            if let liveOutput, let output = outputs.first(where: { $0.device == liveOutput.device }) {
                readings.lines.append("Monitor → " + output.name + " · " + liveOutput.channels)
            } else { readings.lines.append("Software monitoring off") }
            if let destination { readings.lines.append(destination.appending(path: "Take.caf").path(percentEncoded: false)) }
            readings.lines.append(contentsOf: notices)
            readings.headline = "\(savedInputs.count) inputs · \(hardwareRate.formatted()) Hz"
            recordingStart = .now
            diskCheck = recordingStart
            fileChannels = channels
            reserve = Int64(min(1_000_000, max(0, defaults.integer(forKey: "minimumRecordingSpaceMB")))) * 1_000_000
        } catch {
            stagedCaptions?.ended.store(true, ordering: .releasing)
            stagedCaptionTask?.cancel()
            // A failed start can still leave usable audio on disk. Flush the recorder and preserve
            // any nonempty prefix for recovery.
            _ = armedRecorder?.close()
            let written = armedRecorder?.frameCount ?? 0
            monitor.stop()
            hardware.close()
            if let newFolder, written == 0,
               let audio = try? AVAudioFile(forReading: newFolder.appending(path: "Take.caf")), audio.length == 0 {
                try? FileManager.default.removeItem(at: newFolder)
            }
            throw error
        }
    }

    func recordingOrigin() -> Int? {
        if let measuredOrigin { return measuredOrigin }
        guard let recorder else { return nil }
        // Align an overdub to the backing audio actually heard when capture began. Record the
        // measured origin in the manifest so recovery can place the take the same way.
        measuredOrigin = monitor?.position(atHostTime: recorder.firstHostTime)
        if let measuredOrigin, var manifest, let folder {
            manifest.measuredStartFrame = measuredOrigin
            self.manifest = manifest
            if let data = try? JSONEncoder().encode(manifest) { try? data.write(to: folder.appending(path: "Routes.json"), options: .atomic) }
        }
        return measuredOrigin
    }

    func triggerQuick() { recorder?.trigger() }

    func setPaused(_ paused: Bool) {
        if let recorder, paused != recorder.gate.isPaused {
            (captionFeed?.history ?? cueHistory)?.cue(paused ? "Paused" : "Resumed", at: max(0, Int(recorder.frameCount) - 1))
        }
        recorder?.gate.setPaused(paused)
        lastProgress = .now
    }

    func progress() -> (seconds: Double, peak: Float, levels: [UUID: Float], failed: Bool, reachedLimit: Bool) {
        guard let recorder, let aggregate else { return (0, 0, [:], false, false) }
        let alive = aggregate.isAvailable()
            && (try? CaptureHardware.uint32(aggregate.device, kAudioDevicePropertyDeviceIsAlive)) == 1
            && (try? CaptureHardware.rate(aggregate.device)) == recorder.sampleRate
        let frames = recorder.frameCount
        let received = recorder.receivedFrames
        if lastFrames != received { lastFrames = received; lastProgress = .now }
        let reachedLimit = recorder.gate.frameLimit.map { frames >= $0 } ?? false
        let stalled = !recorder.gate.isPaused && !reachedLimit && lastProgress.duration(to: .now) > .seconds(3)
        let levels = readLevels(at: Int(frames))
        readings.measure(pipes, peaks: levels)
        let elapsed = recordingStart.duration(to: .now).components
        readings.elapsed = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        readings.written = Double(recorder.storedFrames) / recorder.sampleRate
        // Keep filesystem work away from the writer. Check at most once per
        // second and use actual aggregate channels, including unused channels.
        if let folder, ContinuousClock.now >= diskCheck {
            diskCheck = .now + .seconds(1)
            let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            readings.available = values?.volumeAvailableCapacityForImportantUsage
            readings.remaining = readings.available.flatMap {
                RecordingReadings.remaining(bytes: $0, reserve: reserve, channels: fileChannels, rate: recorder.sampleRate)
            }
            if let free = readings.available, free <= reserve {
                readings.interruption = "Recording stopped at the disk space reserve."
            }
        }
        if recorder.status != noErr { readings.interruption = "The recording device or file writer reported an error." }
        if !alive || stalled { readings.interruption = "The recording input stopped delivering audio." }
        let space = readings.remaining.map { " · \(RecordingPathSummary.time($0)) left" } ?? ""
        let first = manifest?.routes.first.map(Self.captionSource) ?? "Input"
        readings.headline = "\(first) · \(recorder.sampleRate.formatted()) Hz · Written \(RecordingPathSummary.time(readings.written))" + space
        let failed = readings.interruption != nil
        if failed { reportInputInterruption(at: Int(frames)) }
        return (Double(frames) / recorder.sampleRate, levels.values.max() ?? 0, levels, failed, reachedLimit)
    }

    private func readLevels(at frame: Int) -> [UUID: Float] {
        let levels = Dictionary(uniqueKeysWithValues: pipes.map { ($0.track, Float(bitPattern: $0.peak.exchange(0, ordering: .relaxed))) })
        if let peak = levels.values.filter(\.isFinite).max() { maximumPeak = max(maximumPeak, peak) }
        let log = captionFeed?.history ?? cueHistory
        if let log, let manifest {
            let readings = manifest.routes.enumerated().compactMap { index, route -> (UUID, String, Range<Int>, Float)? in
                guard let level = levels[route.track] else { return nil }
                let start = manifest.offsets[index]
                return (route.track, Self.captionSource(route), start..<(start + route.route.channels), level)
            }
            log.record(frame: frame, levels: readings)
        }
        let rate = recorder?.sampleRate ?? 48_000
        for input in inputSignals {
            for (kind, position) in input.drain() {
                if kind == .fullScale { overloadWarnings += 1 }
                let time = EditorTime.string(frame: position, rate: rate)
                for source in inputWarningSources[input.channel, default: []] {
                    let key = "\(source.track.uuidString)/\(input.channel)/\(kind.rawValue)"
                    inputWarnings[key] = time + " · " + source.name + ": " + kind.rawValue
                    log?.warning(.init(kind: .warning, range: position..<(position + 1), text: kind.rawValue,
                                       source: source.name, channelRange: input.channel..<(input.channel + 1), track: source.track))
                }
            }
        }
        return levels
    }

    private func reportInputInterruption(at frame: Int) {
        guard !interruptionReported else { return }
        interruptionReported = true
        let text = readings.interruption ?? "The recording input stream was interrupted"
        let channel = inputSignals.first?.channel ?? manifest?.offsets.first ?? 0
        let start = max(0, frame - 1)
        inputWarnings["interrupt"] = EditorTime.string(frame: start, rate: recorder?.sampleRate ?? 48_000) + " · " + text
        (captionFeed?.history ?? cueHistory)?.warning(.init(kind: .warning, range: start..<(start + 1), text: text,
            source: "Recording input", channelRange: channel..<(channel + 1)))
    }

    private static func signalSource(_ input: ArmedInput, index: Int) -> String {
        [input.displayName, input.sourceName, "Channel \(input.route.firstChannel + index + 1)"].compactMap { $0 }.joined(separator: " · ")
    }

    private static func captionSource(_ input: ArmedInput) -> String {
        let source = [input.displayName, input.sourceName].compactMap { $0 }.joined(separator: " · ")
        let first = input.route.firstChannel + 1, count = input.route.channels
        let channels = count == 1 ? "Channel \(first)" : "Channels \(first)–\(first + count - 1)"
        return source.isEmpty ? channels : source + " · " + channels
    }

    func finish() async throws -> CaptureResult { try await finish(interrupted: false) }

    func finish(interrupted: Bool) async throws -> CaptureResult {
        guard let recorder, let folder, let manifest else { throw TimelineFailure.invalid("No recording is active.") }
        finishing = true
        defer { captureUse = nil; finishing = false }
        let origin = recordingOrigin()
        let waiting = recorder.waitingForTrigger
        // Stop the callback and flush the file before reading its final frame count or persisting
        // history against it.
        let status = recorder.close()
        let frameCount = Int(recorder.frameCount)
        _ = readLevels(at: frameCount)
        let time = recordingStart.duration(to: .now).components
        readings.elapsed = Double(time.seconds) + Double(time.attoseconds) / 1e18
        if status != noErr || interrupted {
            if readings.interruption == nil {
                readings.interruption = status == noErr ? "Recording was interrupted." : "The recording device or file writer reported an error."
            }
            reportInputInterruption(at: frameCount)
        }
        let captions = captionFeed, finishingCaptions = captionTask
        let log = captions?.history ?? cueHistory
        let capturedTrackID = captions == nil ? manifest.routes.first?.track : captionTrackID
        let language = captions == nil ? nil : captionLanguage
        captionFeed = nil
        cueHistory = nil
        captionTask = nil
        captions?.ended.store(true, ordering: .releasing)
        let inserts = finishMonitor()
        let clockWarning = aggregate?.close()
        self.recorder = nil
        self.aggregate = nil
        self.manifest = nil
        self.folder = nil
        do {
            // A stop may race the first trigger. Only discard an empty take
            // after joining the writer and checking the closed file.
            if waiting, frameCount == 0, status == noErr {
                await finishingCaptions?.value
                let empty = try AVAudioFile(forReading: folder.appending(path: "Take.caf"))
                if empty.length == 0 {
                    try FileManager.default.removeItem(at: folder)
                    return CaptureResult(takes: [], warning: "Disarmed without recording.", recoveryFolder: folder,
                                         origin: nil, masterInserts: [])
                }
            }
            let parts = try TakeSegments(folder.appending(path: "Take.caf"))
            let captured = try parts.audio(at: manifest.sampleRate)
            let damaged = parts.incomplete || parts.frames < frameCount
            let tracks = try manifest.capturedTracks(from: captured, inserts: inserts.tracks)
            let stopped = status == noErr ? nil : "Recording stopped early (Core Audio \(status)). The recovered audio is available in Recorded Takes."
            var historyWarning: String?, history: RecordingHistory?
            if let log {
                // Wait for the recognition task to drain the accepted audio before stamping and
                // saving the final history.
                await finishingCaptions?.value
                if damaged {
                    log.warning(.init(kind: .warning, range: (parts.frames - 1)..<parts.frames,
                        text: "A take part is missing or unreadable.", source: "Recording file", channelRange: 0..<1))
                }
                log.cue("Recording stopped", at: parts.frames - 1)
                var recorded = log.snapshot(frames: parts.frames)
                recorded.track = capturedTrackID
                recorded.language = language
                history = recorded
                if keepHistory {
                    do { try JSONEncoder().encode(recorded.retained(analysis: keepAnalysis)).write(to: RecordingHistory.location(in: folder), options: .atomic) }
                    catch { historyWarning = "The audio was recorded, but its recording history could not be saved. " + error.localizedDescription }
                }
            }
            let completion = status == noErr && !interrupted && readings.interruption == nil && !damaged ? "Finished" : "Interrupted"
            var completionWarning: String?
            let health = TakeHealth(frames: parts.frames, parts: parts.parts.count, elapsed: readings.elapsed,
                                    remainingBytes: readings.available, peak: maximumPeak,
                                    overloads: overloadWarnings, interruption: readings.interruption)
            do { try JSONEncoder().encode(health).write(to: folder.appending(path: completion), options: .atomic) }
            catch { completionWarning = "AUdit could not mark the take as finished. The audio is in Recorded Takes." }
            captureUse = nil
            if let rows = history?.entries, rows.contains(where: { $0.kind == .warning }) {
                history?.take = RecoverableTake(id: folder, date: .now, seconds: Double(parts.frames) / parts.rate,
                    bytes: parts.bytes, finished: completion == "Finished" && completionWarning == nil,
                    hasHistory: keepHistory && historyWarning == nil, parts: parts.parts.count, incomplete: damaged,
                    health: health, use: TakeUse.claim(folder), recentEvents: rows, recentRate: parts.rate)
            }
            let recovered = damaged ? "A take part is missing or unreadable. Only the continuous audio before it was restored." : nil
            let warnings = [stopped, readings.interruption, recovered, clockWarning, historyWarning, completionWarning].compactMap { $0 }
            return CaptureResult(takes: tracks, warning: warnings.isEmpty ? nil : warnings.joined(separator: " "),
                                 recoveryFolder: folder, origin: origin, masterInserts: inserts.master, history: history)
        } catch {
            throw TimelineFailure.invalid("\(error.localizedDescription) The original take is in \(folder.path(percentEncoded: false)).")
        }
    }

    func openVSTEditor(for id: UUID, vendor: Bool, window: HostedEditorWindow?) -> Bool {
        guard let bridge = monitor?.vst[id] else { return false }
        bridge.requestEditor(vendor: vendor, window: window)
        return true
    }

    func monitorHealth() -> (missing: Int, failed: Bool, roundTripMS: Double, pluginMS: Double?, outputStopped: Bool) {
        guard let monitor else { return (0, false, 0, nil, false) }
        let inputDropouts = pipes.reduce(0) { $0 + $1.dropped.load(ordering: .relaxed) }
        let missing = monitor.vst.values.reduce(inputDropouts) { $0 + $1.missing.load(ordering: .relaxed) }
        let slowest = monitor.vst.values.map { $0.lastRoundTripNanoseconds.load(ordering: .relaxed) }.max() ?? 0
        return (missing, monitor.vst.values.contains { $0.failed.load(ordering: .acquiring) }, Double(slowest) / 1_000_000, monitor.pluginLatencyMS, monitor.outputStopped)
    }

    func liveUnit(for id: UUID) -> AVAudioUnit? { monitor?.units[id] }

    private func finishMonitor() -> (tracks: [UUID: [PluginInsert]], master: [PluginInsert]) {
        monitor?.stop()
        func saved(_ source: PluginInsert) -> PluginInsert {
            if let vst = monitor?.savedVST[source.id] { return vst }
            var insert = source
            if let au = monitor?.units[insert.id]?.auAudioUnit {
                if let state = au.fullStateForDocument ?? au.fullState {
                    insert.state = (try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)) ?? insert.state
                }
                for parameter in au.parameterTree?.allParameters ?? [] {
                    insert.parameters[String(parameter.address)] = Double(parameter.value)
                }
            }
            return insert
        }
        var chains: [UUID: [PluginInsert]] = [:]
        for input in manifest?.routes ?? [] {
            chains[input.track] = input.inserts.map(saved)
        }
        let master = monitoredMaster.map(saved)
        monitor = nil
        monitoredMaster = []
        pipes.removeAll()
        inputSignals.removeAll()
        inputWarningSources.removeAll()
        return (chains, master)
    }

    func stopChecking() -> (tracks: [UUID: [PluginInsert]], master: [PluginInsert], warning: String?) {
        recorder?.close()
        let chains = finishMonitor()
        let warning = aggregate?.close()
        discardActiveResources()
        return (chains.tracks, chains.master, warning)
    }

    func discardActiveResources() {
        endCaptions()
        pendingStart = nil
        monitoredMaster = []
        monitor?.stop()
        monitor = nil
        pipes.removeAll()
        inputSignals.removeAll()
        inputWarningSources.removeAll()
        inputWarnings.removeAll()
        recorder?.close()
        aggregate?.close()
        recorder = nil
        aggregate = nil
        folder = nil
        captureUse = nil
        manifest = nil
    }
}
