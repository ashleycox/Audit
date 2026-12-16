import CoreAudio
import SwiftUI

struct InputCalibrationSettings: View {
    let defaults: UserDefaults
    @AppStorage(InputCalibration.offsetKey) private var projectOffset = 0
    @State private var devices: [InputChoice] = []
    @State private var outputs: [OutputDevice] = []
    @State private var system: AudioDeviceID = 0
    @State private var uid = ""
    @State private var first = 0
    @State private var rate = 48_000
    @State private var offset = 0
    @State private var revision = UUID()
    @State private var test: Task<Void, Never>?
    @State private var message: String?
    @State private var measured = false
    @State private var milliseconds = false

    private var route: RecordingRoute { .init(source: .device(uid), firstChannel: first, channels: 1) }
    private var input: InputChoice? { devices.first { $0.id == route.source } }
    private var path: InputCalibration.Path? {
        InputCalibration.path(route, rate: Double(rate), defaults: defaults, inputs: devices, outputs: outputs, system: system)
    }

    var body: some View {
        SettingsSection(.calibration) {
            TextField("Project offset (frames)", value: $projectOffset, format: .number)
                .settingIdentifier(InputCalibration.offsetKey)
                .onSubmit { projectOffset = min(768_000, max(-768_000, projectOffset)) }
            Text("Positive values move recorded clips earlier. The project offset adds to the correction measured on this Mac.")
                .font(.callout).foregroundStyle(.secondary)
            SharedSetting("Loopback calibration", pane: .recording, key: InputCalibration.key) {
                selection.disabled(test != nil)
                if let input { calibration(input) }
            }
            .task(id: revision) {
                let inventory = await Task.detached {
                    let inputs = (try? CaptureHardware.hardwareInputs()) ?? []
                    let outputs = (try? OutputRouting.devices()) ?? []
                    let device = (try? CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice)) ?? 0
                    return (inputs, outputs, device)
                }.value
                guard !Task.isCancelled else { return }
                (devices, outputs, system) = inventory
                load()
            }
            .onChange(of: path) { load() }
            .onDisappear { test?.cancel() }
        }
    }

    private var selection: some View {
        Group {
            Picker("Interface", selection: $uid) {
                Text("Choose an input interface").tag("")
                ForEach(devices) { device in
                    if case .device(let id) = device.id { Text(device.name).tag(id) }
                }
            }
            .accessibilityIdentifier(InputCalibration.key)
            .onChange(of: uid) {
                first = 0
                if let hz = input?.rate.flatMap({ Int(exactly: $0) }), DocumentDefaults.rates.contains(hz) { rate = hz }
            }
            if let input {
                Picker("Return channel", selection: $first) {
                    ForEach(0..<input.channels, id: \.self) { Text("\($0 + 1)").tag($0) }
                }.accessibilityIdentifier("calibration.channel")
                Picker("Recording sample rate", selection: $rate) {
                    ForEach(DocumentDefaults.rates, id: \.self) { Text("\($0) Hz").tag($0) }
                }.accessibilityIdentifier("calibration.rate")
            }
            Button("Refresh Interfaces") { revision = UUID() }.accessibilityIdentifier("calibration.refresh")
        }
    }

    @ViewBuilder private func calibration(_ input: InputChoice) -> some View {
        let applied = InputCalibration.correction(for: route, rate: Double(rate), path: path, defaults: defaults, inProject: true)
        if let path {
            let output = outputs.first { $0.id == path.outputUID }?.name ?? "Output"
            Text("\(input.name) · \(path.rate) Hz · \(path.inputBuffer) frames in\n\(output) · \(path.outputRate) Hz · \(path.outputBuffer) frames out")
                .font(.callout)
            Text("Connect output \(max(1, path.outputPair)) to input \(first + 1) with a cable. Turn off hardware monitoring. The test plays two short bursts.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Offset units", selection: $milliseconds) {
                Text("Frames").tag(false)
                Text("Milliseconds").tag(true)
            }.accessibilityIdentifier("calibration.units")
            TextField(milliseconds ? "Offset (ms)" : "Offset (frames)", value: offsetField, format: .number.precision(.fractionLength(0...4)))
                .accessibilityIdentifier("recordingOffsets").disabled(test != nil)
            HStack {
                Button(test == nil ? "Run Loopback Test" : "Cancel Test") { run(path) }
                    .accessibilityIdentifier("calibration.run")
                Button("Save Correction") {
                    do {
                        try InputCalibration(path: path, frames: offset, date: Date(), measured: measured).save(to: defaults)
                        message = "Saved on this Mac."
                        revision = UUID()
                    } catch { message = error.localizedDescription }
                }.disabled(test != nil).accessibilityIdentifier("calibration.save")
            }
        } else {
            Text("Select the interface’s current sample rate and a connected monitoring output before calibrating.")
                .foregroundStyle(.secondary)
        }
        LabeledContent("Applied correction", value: "\(applied.frames) + \(applied.project) = \(applied.total) frames")
        Text(applied.note).font(.callout).foregroundStyle(.secondary)
        if let message { Text(message).textSelection(.enabled) }
    }

    private var offsetField: Binding<Double> {
        Binding(get: { milliseconds ? Double(offset) * 1000 / Double(rate) : Double(offset) }, set: { value in
            guard value.isFinite else { return }
            let frames = milliseconds ? value * Double(rate) / 1000 : value
            offset = Int(min(768_000, max(-768_000, frames)).rounded())
            measured = false
        })
    }

    private func load() {
        let applied = InputCalibration.correction(for: route, rate: Double(rate), path: path, defaults: defaults, inProject: false)
        offset = applied.frames
        measured = false
        message = nil
    }

    private func run(_ path: InputCalibration.Path) {
        if let test { test.cancel(); return }
        message = "Measuring…"
        test = Task {
            defer { test = nil }
            do {
                offset = try await LoopbackCalibration().run(path)
                measured = true
                message = "Measured \(offset) frames. Choose Save Correction to use this result."
            } catch is CancellationError { message = nil }
            catch { message = error.localizedDescription }
        }
    }
}
