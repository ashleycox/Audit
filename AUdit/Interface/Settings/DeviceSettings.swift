import CoreAudio
import SwiftUI

struct DeviceSettings: View {
    let defaults: UserDefaults
    var inventory: @Sendable () async throws -> ([OutputDevice], AudioDeviceID) = loadInventory
    @AppStorage("playbackDevice") private var playback = ""
    @AppStorage("monitorDevice") private var monitor = ""
    @AppStorage("playbackPair") private var playbackPair = 0
    @AppStorage("monitorPair") private var monitorPair = 0
    @AppStorage("outputBufferFrames") private var buffer = 0
    @AppStorage("fallbackToSystemOutput") private var fallback = false
    @AppStorage(PlaybackChannelMode.key) private var channelMode = PlaybackChannelMode.stereo
    @State private var outputs: [OutputDevice] = []
    @State private var system: AudioDeviceID = 0
    @State private var refresh = UUID()
    @State private var error: String?
    @State private var testPlayer = AudioTransport()
    @State private var testCompletion: Task<Void, Never>?

    var body: some View {
        Form {
            route("Playback", id: $playback, pair: $playbackPair, monitoring: false)
            route("Input monitoring", id: $monitor, pair: $monitorPair, monitoring: true)
            Section("Output behaviour") {
                PlaybackChannelModePicker(selection: $channelMode)
                    // Each project observes its own route. Keep changes in
                    // this pane scoped to the corresponding playback source.
                    .onChange(of: channelMode) {
                        if defaults === UserDefaults.standard { PlaybackOutput.shared.refreshChannelMode() }
                    }
                Picker("Requested buffer (frames)", selection: $buffer) {
                    Text("Device setting").tag(0)
                    ForEach([32, 64, 128, 256, 512, 1024, 2048], id: \.self) { Text($0.formatted()).tag($0) }
                }.accessibilityIdentifier("outputBufferFrames")
                    .onChange(of: buffer) { stopTest() }
                Toggle("Use the Mac output when the chosen device is missing", isOn: $fallback)
                    .accessibilityIdentifier("fallbackToSystemOutput")
                    .onChange(of: fallback) { stopTest() }
                Text("Routing and the device buffer apply when playback or monitoring starts. A buffer change affects other applications using the same device.")
                    .foregroundStyle(.secondary)
                Button("Refresh Devices") { refresh = UUID() }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }.formStyle(.grouped)
        // An inventory request can outlast the device list that triggered it. Publish the
        // result only while the refresh task is still current.
        .task(id: refresh) {
            do {
                let result = try await inventory()
                guard !Task.isCancelled else { return }
                outputs = result.0
                system = result.1
                error = nil
            } catch { self.error = error.localizedDescription }
        }.onDisappear { stopTest() }
    }

    @concurrent private static func loadInventory() async throws -> ([OutputDevice], AudioDeviceID) {
        (try OutputRouting.devices(), try CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice))
    }
    @ViewBuilder private func route(_ title: String, id: Binding<String>, pair: Binding<Int>, monitoring: Bool) -> some View {
        let chosen = try? OutputRouting.choose(id.wrappedValue, from: outputs, system: system, fallback: fallback)
        let disconnected = !id.wrappedValue.isEmpty && !outputs.contains { $0.id == id.wrappedValue }
        let availablePairs = disconnected ? [] : Array(stride(from: 1, to: chosen?.channels ?? 0, by: 2))
        Section(title) {
            Picker(title + " device", selection: id) {
                Text("Follow Mac output").tag("")
                if disconnected { Text("Disconnected device").tag(id.wrappedValue) }
                ForEach(outputs) { Text($0.name).tag($0.id) }
            }.accessibilityIdentifier(monitoring ? "monitorDevice" : "playbackDevice")
                // Channel-pair indices belong to a particular device. Stop any test on the
                // previous route and select the first pair on the new device.
                .onChange(of: id.wrappedValue) { stopTest(); pair.wrappedValue = 0 }
            Picker(title + " channels", selection: pair) {
                Text("Device layout").tag(0)
                if pair.wrappedValue > 0, !availablePairs.contains(pair.wrappedValue) {
                    Text("Saved pair starting at channel \(pair.wrappedValue)").tag(pair.wrappedValue)
                }
                ForEach(availablePairs, id: \.self) { i in Text("\(i) and \(i + 1)").tag(i) }
            }.accessibilityIdentifier(monitoring ? "monitorPair" : "playbackPair")
                .disabled(disconnected)
                .onChange(of: pair.wrappedValue) { stopTest() }
            if disconnected && chosen != nil {
                Text("Using the Mac output and its device layout until the chosen device reconnects.")
                    .foregroundStyle(.secondary)
            }
            if let chosen {
                LabeledContent("Device status", value: "\(chosen.name), \(chosen.rate.formatted(.number.precision(.fractionLength(0...2)))) Hz, \(chosen.buffer) frames")
                if let latency = chosen.latency, chosen.rate.isFinite, chosen.rate > 0 {
                    let ms = (Double(latency) * 1_000 / chosen.rate).formatted(.number.precision(.fractionLength(0...2)))
                    LabeledContent("Device-reported output latency", value: "\(latency.formatted()) frames (\(ms) ms)")
                }
            }
            HStack {
                Button("Test Left") { test(monitoring, right: false) }.accessibilityIdentifier(title + ".testLeft")
                Button("Test Right") { test(monitoring, right: true) }.accessibilityIdentifier(title + ".testRight")
            }.disabled(chosen == nil)
        }
    }
    private func stopTest() {
        testCompletion?.cancel()
        testCompletion = nil
        testPlayer.stop()
    }

    private func test(_ monitoring: Bool, right: Bool) {
        stopTest()
        let player = AudioTransport(monitoring: monitoring, defaults: defaults, usesListeningMode: false)
        testPlayer = player
        testCompletion = Task {
            defer { player.stop() }
            do {
                let clip = try await Self.testSignal(right: right)
                try Task.checkCancellation()
                try player.start(clip, at: 0, rate: 1, until: clip.frameCount)
                error = nil
                refresh = UUID()
                while player.isRunning { try await Task.sleep(for: .milliseconds(50)) }
                if player.interrupted { error = "The test output stopped. Check the output device." }
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    @concurrent static func testSignal(right: Bool) async throws -> AudioClip {
        try Task.checkCancellation()
        let samples = (0..<12_000).map { i -> Float in
            let fade = min(1, Double(min(i, 11_999 - i)) / 480)
            return Float(0.12 * fade * sin(2 * .pi * 660 * Double(i) / 48_000))
        }
        try Task.checkCancellation()
        let silence = [Float](repeating: 0, count: samples.count)
        return try AudioClip(samples: right ? [silence, samples] : [samples, silence], sampleRate: 48_000)
    }
}
