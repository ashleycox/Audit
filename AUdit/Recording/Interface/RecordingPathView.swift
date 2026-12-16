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
        var numberedName: String?
        var displayName: String { numberedName ?? name }
    }

    var headline = ""
    var lines: [String] = []
    var problem: String?
    var warning: String?
    var omitted: [String] = []
    var duration: Double?
    var awaitingInventory = false

    static func inspect(_ targets: [Target], rate: Double, project: Bool, standalone: Bool,
                        defaults: UserDefaults, inventory: RecordingPathInventory,
                        plan: ProjectRecordingPlan? = nil) -> Self {
        var summary = Self()
        var warnings = [String]()
        var problems = [String]()
        var recordingNames = [String]()
        var devices = Set<CaptureSource>()
        var inputChannels = 0
        var rates = [Double]()
        var overview: [String] = []
        var monitoring = false
        let maySkip = plan?.skipsTracks == true
        var needsPermission = false
        for target in targets {
            do {
                guard let requested = target.route else { throw TimelineFailure.invalid("Choose an input.") }
                let route = try EquipmentRole.resolved(requested, defaults: defaults)
                guard let device = inventory.inputs.first(where: { route.isAvailable(in: $0) }) else {
                    throw TimelineFailure.invalid("Reconnect the input or choose available channels.")
                }
                if case .device = route.source, inventory.denied { needsPermission = true }
                if devices.insert(route.source).inserted {
                    inputChannels += device.channels
                    if let rate = device.rate { rates.append(rate) }
                }
                let start = route.firstChannel + 1
                let channels = route.channels == 1 ? "\(start)" : "\(start)–\(start + route.channels - 1)"
                let label = "\(device.name) · Ch \(channels)"
                overview.append(label)
                recordingNames.append(target.name)
                var line = "\(target.displayName) ← \(label)"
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
                let reason = target.displayName + " · " + error.localizedDescription
                if maySkip && target.route != nil {
                    summary.omitted.append(target.displayName)
                    summary.lines.append("Will skip " + reason)
                } else {
                    problems.append(reason)
                    summary.lines.append(reason)
                }
            }
        }
        if overview.isEmpty && problems.isEmpty { problems.append("No available input.") }
        if needsPermission { problems.append("Allow microphone access for AUdit in System Settings.") }
        if monitoring {
            do {
                let output = try OutputRouting.liveRoute(defaults: defaults, devices: inventory.outputs, system: inventory.system)
                let name = inventory.outputs.first { $0.device == output.device }?.name ?? "Monitoring output"
                summary.lines.append("Monitor → \(name) · \(output.channels)")
            } catch {
                if defaults.bool(forKey: "recordWithoutMonitor") { warnings.append("Software monitoring will be off.") }
                else { problems.append(error.localizedDescription) }
                summary.lines.append(error.localizedDescription)
            }
        } else { summary.lines.append("Software monitoring off") }
        let policy = TakeFilePolicy(defaults)
        let estimatedRate = rates.first ?? rate
        if Set(rates).count > 1 {
            warnings.append("The interfaces have different clocks. Starting may change their shared rate.")
        }
        if let bytes = inventory.bytes {
            let reserve = Int64(min(1_000_000, max(0, defaults.integer(forKey: "minimumRecordingSpaceMB")))) * 1_000_000
            summary.duration = RecordingReadings.remaining(bytes: bytes, reserve: reserve, channels: inputChannels, rate: estimatedRate)
            if bytes <= reserve { problems.append("The recording disk is at the free space reserve.") }
            let reserved = RecordingReadings.remaining(bytes: reserve, reserve: 0, channels: inputChannels, rate: estimatedRate) ?? 0
            summary.lines.append("\(bytes.formatted(.byteCount(style: .file))) free · Reserve \(Self.time(reserved)) at \(estimatedRate.formatted()) Hz, \(inputChannels) channels")
        } else { summary.lines.append("Free space unavailable") }
        // Match the capture manifest. An omitted track must not lend
        // its name to the folder example or count toward the time left.
        let name = policy.name(tracks: recordingNames, now: inventory.date, counter: 1, id: inventory.exampleID)
        summary.lines.append("\(rate.formatted()) Hz destination · 32-bit float CAF · \(policy.rule.rawValue)")
        summary.lines.append(inventory.destination.path(percentEncoded: false) + "\nExample · " + name + "/Take.caf")
        let first = overview.first ?? "No input"
        summary.headline = overview.count > 1 ? "\(overview.count) armed · " + first : first
        summary.headline += " · \(estimatedRate.formatted()) Hz"
        if let duration = summary.duration { summary.headline += " · \(Self.time(duration)) left" }
        summary.problem = problems.isEmpty ? nil : problems.joined(separator: " ")
        summary.warning = warnings.isEmpty ? nil : warnings.joined(separator: " ")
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
    var plan: ProjectRecordingPlan?
    var active: RecordingReadings?
    var preview: RecordingPathInventory?
    var check: RecordingLevelCheck?
    var canCheckInput = true
    var checkSetup: (() -> Void)?
    @State private var expanded = false
    @FocusState private var pathFocused: Bool
    @AccessibilityFocusState private var pathReading: Bool
    @State private var returnToPath = false
    @State private var inventory: RecordingPathInventory?
    @State private var issue: String?
    @State private var refresh = UUID()
    @State private var localCheck = RecordingLevelCheck()

    private var summary: RecordingPathSummary {
        guard var inventory = preview ?? inventory else {
            return RecordingPathSummary(headline: "Checking recording path…", problem: issue, awaitingInventory: true)
        }
        // The document listener may have newer inputs than this path's
        // disk and output inventory. The setup list and F9 use that scan too.
        if preview == nil, let discovered = session?.discoveredInputs { inventory.inputs = discovered }
        return .inspect(targets, rate: rate, project: session != nil, standalone: standalone,
                        defaults: defaults, inventory: inventory, plan: plan)
    }

    var body: some View {
        let path = active == nil ? summary : RecordingPathSummary()
        let title = headline(path)
        let warning = path.problem != nil || path.warning != nil || plan?.skipsTracks == true || plan?.problem != nil
        let symbol = warning ? "exclamationmark.triangle" : "waveform.path"
        Button {
            expanded = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                if let plan {
                    // Never truncate a list into what looks like a complete
                    // set of tracks. Keep the full reading on the button.
                    ViewThatFits(in: .horizontal) {
                        Text(title).fixedSize()
                        if let issue = active?.interruption ?? path.problem, plan.problem == nil {
                            Text(issue).fixedSize()
                            Text("Check recording path").lineLimit(1)
                        } else {
                            Text(plan.summary).fixedSize()
                            Text(plan.counts).lineLimit(1)
                        }
                    }
                } else {
                    Text(title).lineLimit(check == nil ? 1 : nil).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Image(systemName: "chevron.down").font(.caption)
            }
        }
        .buttonStyle(.plain)
        .font(.callout)
        .accessibilityLabel("Recording path")
        .accessibilityValue(title)
        .accessibilityIdentifier("recordPath.open")
        .focused($pathFocused)
        .accessibilityFocused($pathReading)
        .helpTag("Check input channels, timing, monitoring, destination and free space.")
        .popover(isPresented: $expanded) {
            RecordingPathDetails(path: path, session: check == nil ? session : nil, plan: plan, active: active,
                                 hasInput: canCheckInput && targets.first?.route != nil,
                                 meters: localCheck.running ? localCheck.meters : nil, issue: localCheck.error,
                                 checkInput: {
                                     if let checkSetup { closePath(); checkSetup() }
                                     else if !localCheck.running { startCheck() }
                                     else { stop() }
                                 },
                                 refresh: { refresh = UUID() }, done: closePath)
        }
        .task(id: refresh) {
            // A system output switch or a reconnected interface can change
            // readiness without changing any of the selected routes.
            guard preview == nil, active == nil else { return }
            while !Task.isCancelled {
                do {
                    let revision = session?.inputRevision
                    let result = try await RecordingPathInventory.load(bookmark: defaults.data(forKey: "takesFolder"))
                    guard !Task.isCancelled else { return }
                    if let revision { session?.acceptPathInputs(result.inputs, since: revision) }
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
        .onChange(of: expanded) {
            if expanded { refresh = UUID() }
            else {
                stop()
                // Done and Escape restore the opener. A click outside
                // the popover may deliberately choose another editor.
                if returnToPath {
                    returnToPath = false
                    pathFocused = true
                    pathReading = true
                }
            }
        }
        .onDisappear { stop() }
    }

    private func closePath() {
        returnToPath = true
        expanded = false
    }

    /// Once a track is armed, the editor needs warnings and running time.
    /// Keep the full device, channel and timing report a single click away.
    func headline(_ path: RecordingPathSummary) -> String {
        if let problem = active?.interruption { return problem }
        if let plan, !plan.isEmpty {
            if let problem = plan.problem { return problem }
            if let problem = path.problem { return problem + " " + plan.summary }
            if let warning = path.warning { return plan.summary + " " + warning }
            let remaining = active?.remaining ?? path.duration
            return plan.summary + (remaining.map { " \(RecordingPathSummary.time($0)) left" } ?? "")
        }
        if let problem = path.problem ?? path.warning { return problem }
        guard session != nil else {
            // A take becomes active before the first hardware reading.
            // Keep the button legible and named during that handoff.
            let title = active?.headline ?? path.headline
            return title.isEmpty ? "Recording path" : title
        }
        if let active {
            let time = session?.checkingInputs == true || check?.running == true ? "Checking inputs" : "Written " + RecordingPathSummary.time(active.written)
            return time + (active.remaining.map { " · \(RecordingPathSummary.time($0)) left" } ?? "")
        }
        if path.awaitingInventory { return path.headline }
        return "Recording path" + (path.duration.map { " · \(RecordingPathSummary.time($0)) left" } ?? "")
    }

    private func startCheck() {
        guard let route = targets.first?.route else { return }
        localCheck.start([ArmedInput(track: UUID(), route: route)], rate: rate)
    }

    private func stop() { localCheck.stop() }
}

/// Render the same controls in the popover and in an offscreen host. The
/// presenting view owns the input check so closing or refreshing the popover
/// cannot leave a second copy of its capture state running.
struct RecordingPathDetails: View {
    let path: RecordingPathSummary
    var session: TimelineSession?
    var plan: ProjectRecordingPlan?
    var active: RecordingReadings?
    let hasInput: Bool
    let meters: RecordingMeters?
    let issue: String?
    let checkInput: () -> Void
    let refresh: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recording path").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let plan, !plan.isEmpty { Text(plan.summary).fontWeight(.medium) }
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
            if let meters { RecordingInputPeakView(peak: 0, meters: meters) }
            if let issue { Text(issue) }
            HStack {
                if let session {
                    Button(session.checkingInputs ? "Finish Input Check" : "Check Armed Inputs") {
                        if session.checkingInputs { session.endInputCheck() }
                        else { done(); session.startRecording(checking: true) }
                    }.disabled(session.recording || !session.checkingInputs && !session.canCheckArmedInputs)
                        .accessibilityIdentifier("recordPath.check")
                } else if active == nil {
                    Button(meters == nil ? "Check Input" : "Finish Input Check", action: checkInput)
                        .disabled(!hasInput).accessibilityIdentifier("recordPath.check")
                }
                if active == nil {
                    Button("Refresh", action: refresh).accessibilityIdentifier("recordPath.refresh")
                }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.cancelAction).accessibilityIdentifier("recordPath.done")
            }
        }
        .frame(width: 410).padding(16).shortcutScope("Recording Path")
    }
}
