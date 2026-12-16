import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor @Observable final class SpeedMeasurementModel {
    enum Source: String, CaseIterable, Identifiable {
        case device = "Input Device"
        case track = "Project Track"
        var id: Self { self }
    }

    enum Phase: Equatable {
        case idle, starting, monitoring, capturing, analysing, stopping, exporting
    }

    struct Reading {
        let frequency: Double
        let reference: Double
        let nominalRPM: Double?

        var errorPercent: Double { 100 * (frequency / reference - 1) }
        var rpm: Double? { nominalRPM.map { $0 * (frequency / reference) } }
    }

    struct Input: Equatable {
        let route: RecordingRoute
        let offset: Int
        let label: String
    }

    typealias Capture = @Sendable (
        RecordingRoute, Int, Double?, @escaping @Sendable (SpeedCaptureProgress) async -> Void
    ) async throws -> SpeedCapturedSamples?

    private static let inputCapture = SpeedInputCapture()
    private let capture: Capture
    private let loadInputs: @Sendable () async throws -> ([InputChoice], CaptureSource?)
    private let speech: EditorSpeech
    private weak var projectDocument: NSDocument?
    private var projectRevision = 0
    private var choices: [InputChoice] = []
    private var closed = false
    @ObservationIgnored private let decimalInput: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.isLenient = false
        return formatter
    }()
    @ObservationIgnored private(set) var operation: Task<Void, Never>?
    @ObservationIgnored private(set) var inputLoad: Task<Void, Never>?

    var source = Source.device { didSet { if source != oldValue { clearLiveReading() } } }
    // Changing the device invalidates both the old channel offset and the live reading from that
    // route.
    var device: CaptureSource? { didSet { if device != oldValue { channel = 0; clearLiveReading() } } }
    var track: UUID? { didSet { if track != oldValue { trackChannel = 0; clearLiveReading() } } }
    var channel = 0 { didSet { if channel != oldValue { clearLiveReading() } } }
    var trackChannel = 0 { didSet { if trackChannel != oldValue { clearLiveReading() } } }
    var reference = SpeedReference.threePointOneFiveKHz { didSet { if reference != oldValue { clearLiveReading() } } }
    var customReference = "" { didSet { if reference == .custom && customReference != oldValue { clearLiveReading() } } }
    var nominalRPM = "" { didSet { if nominalRPM != oldValue { clearLiveReading() } } }
    var duration = "30"
    var detector = SpeedDetector.rms {
        didSet {
            guard detector != oldValue, let tone = detector.reference else { return }
            reference = tone
            weighting = .standard
        }
    }
    var weighting = SpeedMeasurement.Weighting.standard
    var format = SpeedReportFormat.html
    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    private(set) var targetDuration: Double?
    private(set) var loadingInputs = false
    private(set) var report: SpeedMeasurementReport?
    private(set) var liveReading: Reading?
    private(set) var liveProblem: String?
    private(set) var status: String?
    private(set) var failure: String?
    private(set) var inputFailure: String?

    init(document: NSDocument? = nil, speech: EditorSpeech = EditorSpeech(),
         loadInputs: @escaping @Sendable () async throws -> ([InputChoice], CaptureSource?) = RecordingRouteFields.inventory,
         capture: Capture? = nil) {
        projectDocument = document
        self.speech = speech
        self.loadInputs = loadInputs
        let inputCapture = Self.inputCapture
        self.capture = capture ?? { route, offset, duration, progress in
            try await inputCapture.run(route: route, channelOffset: offset, duration: duration, onProgress: progress)
        }
    }

    var isBusy: Bool { phase != .idle }
    var canStop: Bool { [.starting, .monitoring, .capturing, .analysing].contains(phase) }
    var stopTitle: String { targetDuration == nil ? "Stop" : "Cancel Capture" }

    var devices: [InputChoice] {
        choices.filter { choice in if case .device = choice.id { true } else { false } }
    }

    var tracks: [TimelineTrack] {
        _ = projectRevision
        guard let projectDocument, NSDocumentController.shared.documents.contains(where: { $0 === projectDocument }) else { return [] }
        return projectDocument.activeTimeline?.project.tracks ?? []
    }

    var selectedTrack: TimelineTrack? { tracks.first { $0.id == track } }
    var selectedDevice: InputChoice? { devices.first { $0.id == device } }
    var trackChannelCount: Int? {
        guard let count = selectedTrack?.input?.channels, SpeedInputCapture.channelCounts.contains(count) else { return nil }
        return count
    }

    var input: Input? {
        switch source {
        case .device:
            guard let selectedDevice, (0..<selectedDevice.channels).contains(channel) else { return nil }
            return Input(route: .init(source: selectedDevice.id, firstChannel: channel, channels: 1), offset: 0,
                         label: "Device \(selectedDevice.name), channel \(channel + 1)")
        case .track:
            guard let selectedTrack, let route = selectedTrack.input, route.firstChannel >= 0,
                  SpeedInputCapture.channelCounts.contains(route.channels), (0..<route.channels).contains(trackChannel),
                  let choice = choices.first(where: { $0.id == route.source }),
                  route.firstChannel < choice.channels, route.channels <= choice.channels - route.firstChannel else { return nil }
            let name = TrackNames(tracks: tracks)[selectedTrack]
            let label = name.hasPrefix("Track ") ? name : "Track " + name
            return Input(route: route, offset: trackChannel,
                         label: "\(label), \(choice.name), channel \(route.firstChannel + trackChannel + 1)")
        }
    }

    var inputNote: String? {
        guard !loadingInputs else { return "Looking for inputs…" }
        if let inputFailure { return inputFailure }
        if source == .track {
            if tracks.isEmpty { return "Open a project with tracks to use a track input." }
            guard let selectedTrack else { return "Choose a track." }
            guard selectedTrack.input != nil else { return "Choose a recording input in Track Settings for this track." }
            return input?.label ?? "The track’s input or channel is unavailable. Reconnect it and refresh inputs."
        }
        return selectedDevice == nil ? "Choose an available device. Refresh inputs after connecting a device." : nil
    }

    var displayReading: Reading? {
        if isBusy && phase != .exporting { return liveReading }
        if let liveReading { return liveReading }
        return report.map { .init(frequency: $0.result.frequency, reference: $0.reference, nominalRPM: $0.nominalRPM) }
    }

    func useProject(_ document: NSDocument?) {
        guard !isBusy else { return }
        projectDocument = document
        projectDidChange()
    }

    func projectDidChange() {
        projectRevision += 1
        guard !isBusy else { return }
        if !tracks.contains(where: { $0.id == track }) {
            track = tracks.first(where: { $0.input != nil })?.id ?? tracks.first?.id
            if tracks.isEmpty { source = .device }
        }
        if let count = trackChannelCount, !(0..<count).contains(trackChannel) {
            trackChannel = 0
        }
    }

    func trackRouteDidChange() {
        projectDidChange()
        if source == .track, !isBusy { clearLiveReading() }
    }

    func refreshInputs() {
        guard !closed, !isBusy, !loadingInputs else { return }
        loadingInputs = true
        inputFailure = nil
        inputLoad = Task { [weak self, loadInputs] in
            guard let self else { return }
            defer { self.loadingInputs = false; self.inputLoad = nil }
            do {
                let (choices, preferred) = try await loadInputs()
                try Task.checkCancellation()
                self.choices = choices.filter { SpeedInputCapture.channelCounts.contains($0.channels) }
                if self.device == nil {
                    self.device = self.devices.first { $0.id == preferred }?.id ?? self.devices.first?.id
                } else if let selectedDevice, !(0..<selectedDevice.channels).contains(channel) {
                    channel = 0
                }
                self.projectDidChange()
            } catch where Task.isCancelled || error is CancellationError {} catch {
                self.inputFailure = error.localizedDescription
            }
        }
    }

    func referenceFrequency(locale: Locale) -> Double? {
        if let hertz = reference.hertz { return hertz }
        return number(customReference, in: SpeedMeasurement.referenceRange, locale: locale)
    }

    func durationSeconds(locale: Locale) -> Double? {
        number(duration, in: SpeedInputCapture.durationRange, locale: locale)
    }

    func settingsIssue(timed: Bool, locale: Locale) -> String? {
        guard referenceFrequency(locale: locale) != nil else { return "Enter a frequency from 200 to 50,000 Hz." }
        if !nominalRPM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rpmValue(locale: locale) == nil {
            return "Enter a nominal speed greater than 0 and up to 100,000 RPM, or clear the field."
        }
        if timed {
            guard let seconds = durationSeconds(locale: locale) else { return "Enter a capture duration from 1 to 120 seconds." }
            guard seconds >= detector.minimumDuration else {
                return "This method needs at least \(detector.minimumDuration.formatted()) seconds."
            }
        }
        return nil
    }

    func canStart(timed: Bool, locale: Locale) -> Bool {
        !isBusy && !loadingInputs && inputFailure == nil && input != nil && settingsIssue(timed: timed, locale: locale) == nil
    }

    func start(timed: Bool, locale: Locale) {
        guard !closed, canStart(timed: timed, locale: locale), let input, let reference = referenceFrequency(locale: locale) else { return }
        let seconds = timed ? durationSeconds(locale: locale) : nil
        // Capture the method and reference inputs at startup. The report then describes the run
        // even if the window's draft later changes.
        let (detector, weighting, nominalRPM, date) = (self.detector, self.weighting, rpmValue(locale: locale), Date())
        phase = .starting
        elapsed = 0
        targetDuration = seconds
        failure = nil
        status = nil
        clearLiveReading()
        operation = Task { [weak self, capture] in
            defer {
                if let self {
                    self.finish()
                    if self.input != input { self.clearLiveReading() }
                }
            }
            do {
                let captured = try await capture(input.route, input.offset, seconds) { [weak self] progress in
                    await self?.update(progress, reference: reference, nominalRPM: nominalRPM, timed: timed)
                }
                try Task.checkCancellation()
                // A timed run returns samples for a report. Live monitoring updates the readout
                // through progress and may finish without a sample to export.
                if let captured {
                    self?.phase = .analysing
                    let result = try await Self.measure(captured, reference: reference, weighting: weighting)
                    try Task.checkCancellation()
                    self?.report = SpeedMeasurementReport(date: date, source: input.label, reference: reference, nominalRPM: nominalRPM,
                                                          detector: detector, weighting: weighting, result: result)
                    self?.clearLiveReading()
                    self?.status = "Capture complete."
                    self?.speech.speak("Capture complete.")
                }
            } catch where Task.isCancelled || error is CancellationError {
                if timed { self?.clearLiveReading() }
                if self?.failure == nil { self?.status = timed ? "Capture cancelled." : "Live reading stopped." }
            } catch {
                self?.clearLiveReading()
                self?.failure = error.localizedDescription
                self?.speech.speak(error.localizedDescription)
            }
        }
    }

    private func update(_ progress: SpeedCaptureProgress, reference: Double, nominalRPM: Double?, timed: Bool) async {
        guard !Task.isCancelled, phase != .stopping else { return }
        phase = timed ? .capturing : .monitoring
        elapsed = progress.elapsed
        // Check this limit again when the device reveals its actual sample rate. The settings form
        // validates the reference independently of the device.
        guard progress.sampleRate * 0.45 >= reference else {
            let failure = "The reference tone is too high for this input’s sample rate."
            self.failure = failure
            speech.speak(failure)
            stop()
            return
        }
        guard let preview = progress.preview else { return }
        do {
            let frequency = try await Self.measureLive(preview, reference: reference)
            try Task.checkCancellation()
            // Measurement can finish after Stop has begun. Skip the UI update if that live reading
            // is already being torn down.
            guard phase != .stopping else { return }
            liveReading = .init(frequency: frequency, reference: reference, nominalRPM: nominalRPM)
            liveProblem = nil
        } catch where Task.isCancelled || error is CancellationError {} catch {
            liveReading = nil
            liveProblem = error.localizedDescription
        }
    }

    func stop() {
        guard canStop else { return }
        phase = .stopping
        operation?.cancel()
    }

    func close() {
        closed = true
        operation?.cancel()
        inputLoad?.cancel()
    }

    var canExport: Bool { phase == .idle && report != nil }

    func export(from window: NSWindow?) {
        guard canExport, let report, let window, window.attachedSheet == nil else { return }
        let format = format
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .html ? .html : .commaSeparatedText]
        panel.nameFieldStringValue = "Speed Measurement." + format.rawValue.lowercased()
        panel.prompt = "Export"
        phase = .exporting
        failure = nil
        status = nil
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.closed else { return }
            guard response == .OK, let url = panel.url else { self.finish(); return }
            self.operation = Task { [weak self] in
                defer { self?.finish() }
                do {
                    try await report.write(to: url, format: format)
                    try Task.checkCancellation()
                    self?.status = "Report exported."
                    self?.speech.speak("Report exported.")
                } catch where Task.isCancelled || error is CancellationError {} catch {
                    self?.failure = error.localizedDescription
                    self?.speech.speak(error.localizedDescription)
                }
            }
        }
    }

    private func finish() {
        phase = .idle
        targetDuration = nil
        operation = nil
        projectDidChange()
    }

    private func clearLiveReading() {
        liveReading = nil
        liveProblem = nil
    }

    private func rpmValue(locale: Locale) -> Double? {
        number(nominalRPM, in: Double.leastNonzeroMagnitude...100_000, locale: locale)
    }

    private func number(_ text: String, in range: ClosedRange<Double>, locale: Locale) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if decimalInput.locale != locale { decimalInput.locale = locale }
        // FormatStyle accepts a valid prefix. These fields require the entire number.
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var consumed = fullRange
        var parsed: AnyObject?
        guard (try? decimalInput.getObjectValue(&parsed, for: text, range: &consumed)) != nil,
              consumed == fullRange, let value = (parsed as? NSNumber)?.doubleValue, range.contains(value) else { return nil }
        return value
    }

    @concurrent private static func measure(_ capture: SpeedCapturedSamples, reference: Double,
                                            weighting: SpeedMeasurement.Weighting) async throws -> SpeedMeasurement.Result {
        try SpeedMeasurement.analyze(samples: capture.samples, sampleRate: capture.sampleRate, referenceFrequency: reference, weighting: weighting)
    }

    @concurrent private static func measureLive(_ capture: SpeedCapturedSamples, reference: Double) async throws -> Double {
        try SpeedMeasurement.liveFrequency(samples: capture.samples, sampleRate: capture.sampleRate, referenceFrequency: reference)
    }
}
