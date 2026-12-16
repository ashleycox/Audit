import AVFoundation
import CoreAudio
import SwiftUI

struct RecordingPathInventory: Sendable {
    var inputs: [InputChoice]
    var outputs: [OutputDevice]
    var system: AudioDeviceID
    var destination: URL
    var bytes: Int64?
    var denied = false
    var date = Date.now
    var exampleID = UUID()

    @concurrent static func load(bookmark: Data?) async throws -> Self {
        let directory = try WorkingFolders.takes(bookmark: bookmark, create: false)
        var volume = directory
        while !FileManager.default.fileExists(atPath: volume.path) && volume.pathComponents.count > 1 {
            volume.deleteLastPathComponent()
        }
        guard FileManager.default.isWritableFile(atPath: volume.path) else {
            throw TimelineFailure.invalid("The recording folder is not writable.")
        }
        let capacity = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Self(inputs: try CaptureHardware.sources(), outputs: (try? OutputRouting.devices()) ?? [],
                    system: (try? CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice)) ?? 0,
                    destination: directory, bytes: capacity?.volumeAvailableCapacityForImportantUsage,
                    denied: [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)))
    }
}

/// A snapshot for the preflight button and its line-check popover. The capture
/// actor revalidates the route at start. Displaying this view never opens a
/// microphone or starts a Core Audio tap.
struct RecordingPathSummary: Sendable {
    struct Target: Hashable, Sendable {
        var name: String
        var route: RecordingRoute?
        var monitor = false
    }

    var headline = ""
    var lines: [String] = []
    var problem: String?
    var warning: String?
    var duration: Double?

    static func inspect(_ targets: [Target], rate: Double, project: Bool, standalone: Bool,
                        defaults: UserDefaults, inventory: RecordingPathInventory) -> Self {
        var summary = Self()
        var devices = Set<CaptureSource>()
        var inputChannels = 0
        var rates = [Double]()
        var overview: [String] = []
        var monitoring = false
        let maySkip = project && defaults.bool(forKey: "recordAvailableInputs")
        for target in targets {
            do {
                guard let requested = target.route else { throw TimelineFailure.invalid("Choose an input.") }
                let route = try EquipmentRole.resolved(requested, defaults: defaults)
                guard let device = inventory.inputs.first(where: { $0.id == route.source }),
                      route.channels > 0, route.channels <= device.channels,
                      (0...(device.channels - route.channels)).contains(route.firstChannel) else {
                    throw TimelineFailure.invalid("Reconnect the input or choose available channels.")
                }
                if case .device = route.source, inventory.denied {
                    summary.problem = "Allow microphone access for AUdit in System Settings."
                }
                if devices.insert(route.source).inserted {
                    inputChannels += device.channels
                    if let rate = device.rate { rates.append(rate) }
                }
                let start = route.firstChannel + 1
                let channels = route.channels == 1 ? "\(start)" : "\(start)–\(start + route.channels - 1)"
                let label = "\(device.name) · Ch \(channels)"
                overview.append(label)
                var line = "\(target.name) ← \(label)"
                if let rate = device.rate { line += " · \(rate.formatted()) Hz" }
                if let buffer = device.buffer { line += " · \(buffer) frames" }
                if let latency = device.latency { line += " · Input latency \(latency) frames" }
                if !standalone {
                    let path = InputCalibration.path(route, rate: rate, defaults: defaults, inputs: inventory.inputs,
                                                     outputs: inventory.outputs, system: inventory.system)
                    let adjustment = InputCalibration.correction(for: route, rate: rate, path: path, defaults: defaults, inProject: project)
                    line += "\nTiming \(adjustment.frames) + \(adjustment.project) = \(adjustment.total) frames · " + adjustment.note
                }
                if target.monitor { monitoring = true; line += "\nSoftware monitoring on" }
                summary.lines.append(line)
            } catch {
                let reason = target.name + " · " + error.localizedDescription
                if maySkip && target.route != nil { summary.warning = "Skipped · " + reason }
                else { summary.problem = reason }
                summary.lines.append(reason)
            }
        }
        if overview.isEmpty { summary.problem = summary.problem ?? "No available input." }
        if monitoring {
            do {
                let output = try OutputRouting.liveRoute(defaults: defaults, devices: inventory.outputs, system: inventory.system)
                let name = inventory.outputs.first { $0.device == output.device }?.name ?? "Monitoring output"
                summary.lines.append("Monitor → \(name) · \(output.channels)")
            } catch {
                if defaults.bool(forKey: "recordWithoutMonitor") { summary.warning = "Software monitoring will be off." }
                else { summary.problem = error.localizedDescription }
                summary.lines.append(error.localizedDescription)
            }
        } else { summary.lines.append("Software monitoring off") }
        let policy = TakeFilePolicy(defaults)
        let estimatedRate = rates.first ?? rate
        if Set(rates).count > 1 {
            summary.warning = "The interfaces have different clocks. Starting may change their shared rate."
        }
        if let bytes = inventory.bytes {
            let reserve = Int64(min(1_000_000, max(0, defaults.integer(forKey: "minimumRecordingSpaceMB")))) * 1_000_000
            summary.duration = RecordingReadings.remaining(bytes: bytes, reserve: reserve, channels: inputChannels, rate: estimatedRate)
            if bytes <= reserve { summary.problem = "The recording disk is at the free space reserve." }
            let reserved = RecordingReadings.remaining(bytes: reserve, reserve: 0, channels: inputChannels, rate: estimatedRate) ?? 0
            summary.lines.append("\(bytes.formatted(.byteCount(style: .file))) free · Reserve \(Self.time(reserved)) at \(estimatedRate.formatted()) Hz, \(inputChannels) channels")
        } else { summary.lines.append("Free space unavailable") }
        let name = policy.name(tracks: targets.map(\.name), now: inventory.date, counter: 1, id: inventory.exampleID)
        summary.lines.append("\(rate.formatted()) Hz destination · 32-bit float CAF · \(policy.rule.rawValue)")
        summary.lines.append(inventory.destination.path(percentEncoded: false) + "\nExample · " + name + "/Take.caf")
        let first = overview.first ?? "No input"
        summary.headline = overview.count > 1 ? "\(overview.count) armed · " + first : first
        summary.headline += " · \(estimatedRate.formatted()) Hz"
        if let duration = summary.duration { summary.headline += " · \(Self.time(duration)) left" }
        return summary
    }

    static func time(_ seconds: Double) -> String {
        Duration.seconds(min(999_999_999, max(0, seconds))).formatted(.time(pattern: .hourMinuteSecond))
    }
}

struct RecordingPathView: View {
    let targets: [RecordingPathSummary.Target]
    let rate: Double
    let defaults: UserDefaults
    var standalone = false
    var session: TimelineSession?
    var active: RecordingReadings?
    var preview: RecordingPathInventory?
    @State private var expanded = false
    @State private var inventory: RecordingPathInventory?
    @State private var issue: String?
    @State private var refresh = UUID()
    @State private var checking: Task<Void, Never>?
    @State private var checked = RecordingMeters()
    @State private var testIssue: String?

    private var summary: RecordingPathSummary {
        guard let inventory = preview ?? inventory else {
            return RecordingPathSummary(headline: "Checking recording path…", problem: issue)
        }
        return .inspect(targets, rate: rate, project: session != nil, standalone: standalone, defaults: defaults, inventory: inventory)
    }

    var body: some View {
        let path = active == nil ? summary : RecordingPathSummary()
        let title = active?.headline ?? path.problem ?? path.warning ?? path.headline
        let symbol = active == nil && path.problem != nil ? "exclamationmark.triangle" : "waveform.path"
        Button {
            expanded = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption)
            }
        }
        .buttonStyle(.plain)
        .font(.callout)
        .accessibilityLabel("Recording path")
        .accessibilityValue(title)
        .accessibilityIdentifier("recordPath.open")
        .helpTag("Check input channels, timing, monitoring, destination and free space.")
        .popover(isPresented: $expanded) { details(path) }
        .task(id: refresh) {
            // A system output switch or a reconnected interface can change
            // readiness without changing any of the selected routes.
            guard preview == nil, active == nil else { return }
            while !Task.isCancelled {
                do {
                    let result = try await RecordingPathInventory.load(bookmark: defaults.data(forKey: "takesFolder"))
                    guard !Task.isCancelled else { return }
                    inventory = result
                    issue = nil
                } catch is CancellationError { return } catch {
                    guard !Task.isCancelled else { return }
                    inventory = nil
                    issue = error.localizedDescription
                }
                do { try await Task.sleep(for: .seconds(expanded ? 2 : 5)) } catch { return }
            }
        }
        .onChange(of: active == nil) { stop(); refresh = UUID() }
        .onChange(of: targets) { stop(); refresh = UUID() }
        .onChange(of: expanded) { if expanded { refresh = UUID() } else { stop() } }
        .onDisappear { stop() }
    }

    func details(_ path: RecordingPathSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recording path").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let active {
                        RecordingHealthView(readings: active)
                        ForEach(Array(active.lines.enumerated()), id: \.offset) { _, text in Text(text) }
                    } else {
                        if let problem = path.problem { Label(problem, systemImage: "exclamationmark.triangle") }
                        if let warning = path.warning { Label(warning, systemImage: "exclamationmark.triangle") }
                        ForEach(Array(path.lines.enumerated()), id: \.offset) { _, text in Text(text) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }.frame(minHeight: 142, idealHeight: 210, maxHeight: 250)
            if checking != nil { RecordingInputPeakView(peak: 0, meters: checked) }
            if let testIssue { Text(testIssue) }
            HStack {
                if let session {
                    Button(session.checkingInputs ? "Finish Input Check" : "Check Armed Inputs") {
                        if session.checkingInputs { session.endInputCheck() }
                        else { expanded = false; session.startRecording(checking: true) }
                    }.disabled(session.recording || !session.checkingInputs && !session.canPerform(.record))
                        .accessibilityIdentifier("recordPath.check")
                } else if active == nil {
                    Button(checking == nil ? "Check Input" : "Finish Input Check") {
                        if checking == nil { startCheck() } else { stop() }
                    }.disabled(targets.first?.route == nil).accessibilityIdentifier("recordPath.check")
                }
                if active == nil {
                    Button("Refresh") { refresh = UUID() }.accessibilityIdentifier("recordPath.refresh")
                }
                Spacer()
                Button("Done") { expanded = false }.keyboardShortcut(.cancelAction).accessibilityIdentifier("recordPath.done")
            }
        }
        .frame(width: 410).padding(16).shortcutScope("Recording Path")
    }

    private func startCheck() {
        guard let route = targets.first?.route else { return }
        let input = ArmedInput(track: UUID(), route: route)
        checked = RecordingMeters()
        testIssue = nil
        checking = Task {
            let capture = RecordingSession()
            do {
                try await capture.start([input], projectRate: rate, at: 0, checking: true)
                while !Task.isCancelled {
                    let progress = await capture.progress()
                    if let readings = await capture.meterReadings() { checked.update(readings) }
                    if progress.failed { testIssue = checked.current.interruption; break }
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch is CancellationError {} catch { testIssue = error.localizedDescription }
            await capture.discardActiveResources()
            if !Task.isCancelled { checking = nil }
        }
    }

    private func stop() { checking?.cancel(); checking = nil }
}
