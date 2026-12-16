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
    @AppStorage("playbackRole") private var playbackRole = ""
    @AppStorage("monitorRole") private var monitorRole = ""
    @AppStorage(EquipmentRole.libraryKey) private var roles: Data?
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    private var local: UserDefaults { navigation?.project?.local ?? defaults }
    @AppStorage(PlaybackChannelMode.key) private var channelMode = PlaybackChannelMode.stereo
    @State private var outputs: [OutputDevice] = []
    @State private var system: AudioDeviceID = 0
    @State private var refresh = UUID()
    @State private var error: String?
    @State private var testPlayer = AudioTransport()
    @State private var testCompletion: Task<Void, Never>?

    var body: some View {
        Form {
            route("Playback", id: $playback, pair: $playbackPair, role: $playbackRole, monitoring: false)
            route("Monitor input", id: $monitor, pair: $monitorPair, role: $monitorRole, monitoring: true)
            Section("Listening") {
                PlaybackChannelModePicker(selection: $channelMode)
                    .projectSetting(PlaybackChannelMode.key)
                    // Each project observes its own route. Keep changes in
                    // this pane scoped to the corresponding playback source.
                    .onChange(of: channelMode) {
                        if defaults === UserDefaults.standard { PlaybackOutput.shared.refreshChannelMode() }
                    }
                Button("Refresh Devices") { refresh = UUID() }
            }
            SettingsSection(.deviceBehaviour) {
                Picker("Requested buffer (frames)", selection: $buffer) {
                    Text("Device setting").tag(0)
                    ForEach([32, 64, 128, 256, 512, 1024, 2048], id: \.self) { Text($0.formatted()).tag($0) }
                }.settingIdentifier("outputBufferFrames")
                    .onChange(of: buffer) { stopTest() }
                Toggle("Use the Mac output if the playback device is missing", isOn: $fallback)
                    .settingIdentifier("fallbackToSystemOutput")
                    .onChange(of: fallback) { stopTest() }
                Text("Routing and the buffer apply at the next start. Changing a device buffer can affect other apps. Listening controls leave the mix and exported audio unchanged.")
                    .foregroundStyle(.secondary)
            }
            MeterProfileSettings()
            EquipmentRoleSettings(defaults: defaults, outputs: outputs, revision: $refresh)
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

    @concurrent static func loadInventory() async throws -> ([OutputDevice], AudioDeviceID) {
        (try OutputRouting.devices(), try CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice))
    }
    @ViewBuilder private func route(_ title: String, id: Binding<String>, pair: Binding<Int>,
                                    role: Binding<String>, monitoring: Bool) -> some View {
        let _ = roles
        let kind: EquipmentRole.Kind = monitoring ? .monitor : .playback
        let options = EquipmentRole.library(defaults).filter { $0.kind == kind }
        let request = OutputRouting.Request(monitoring: monitoring, defaults: defaults)
        let chosen = request.unresolved && !request.fallback ? nil :
            try? OutputRouting.choose(request.uid, from: outputs, system: system, fallback: request.fallback)
        let disconnected = request.unresolved || (!request.uid.isEmpty && !outputs.contains { $0.id == request.uid })
        let valid = disconnected && request.fallback || request.pair == 0 || request.pair < (chosen?.channels ?? 0)
        Section(title) {
            if !options.isEmpty || !role.wrappedValue.isEmpty {
                Picker(title + " role", selection: role) {
                    Text("Direct device").tag("")
                    if !role.wrappedValue.isEmpty, !options.contains(where: { $0.id.uuidString == role.wrappedValue }) {
                        Text("Missing role").tag(role.wrappedValue)
                    }
                    ForEach(options) { Text($0.name).tag($0.id.uuidString) }
                }
                .settingIdentifier(monitoring ? "monitorRole" : "playbackRole")
                .onChange(of: role.wrappedValue) { stopTest() }
            }
            if role.wrappedValue.isEmpty {
                directRoute(title, id: id, pair: pair, monitoring: monitoring, disconnected: disconnected,
                            channels: chosen?.channels ?? 0)
            }
            if disconnected && chosen != nil {
                Text("Using the Mac output and its device layout until the chosen device reconnects.")
                    .foregroundStyle(.secondary)
            }
            if let chosen {
                let channels = disconnected ? "Device layout" : OutputRouting.Route(pair: request.pair).channels
                LabeledContent("Device status", value: "\(chosen.name), \(chosen.rate.formatted(.number.precision(.fractionLength(0...2)))) Hz, \(chosen.buffer) frames")
                LabeledContent("Hardware channels", value: "\(chosen.channels) · \(channels)")
                if let latency = chosen.latency, chosen.rate.isFinite, chosen.rate > 0 {
                    let ms = (Double(latency) * 1_000 / chosen.rate).formatted(.number.precision(.fractionLength(0...2)))
                    LabeledContent("Device-reported output latency", value: "\(latency.formatted()) frames (\(ms) ms)")
                }
                if buffer > 0 && UInt32(exactly: buffer) != chosen.buffer {
                    Text("The next start requests \(buffer) frames for all apps using this device.").font(.callout)
                }
                if !valid { Text("The selected channels are unavailable.") }
                if monitoring && valid { confirmation(for: chosen, pair: request.pair) }
            } else if !outputs.isEmpty {
                Text(request.description(devices: outputs, system: system)).foregroundStyle(.secondary)
            }
            HStack {
                // The monitor title changed. Keep the original shortcut IDs.
                let prefix = monitoring ? "Input monitoring" : "Playback"
                Button("Test Left") { test(monitoring, right: false) }.accessibilityIdentifier(prefix + ".testLeft")
                Button("Test Right") { test(monitoring, right: true) }.accessibilityIdentifier(prefix + ".testRight")
            }.disabled(chosen == nil || !valid)
        }
    }

    @ViewBuilder private func directRoute(_ title: String, id: Binding<String>, pair: Binding<Int>, monitoring: Bool,
                                          disconnected: Bool, channels: Int) -> some View {
        let availablePairs = disconnected ? [] : Array(stride(from: 1, to: channels, by: 2))
        // Only choosing another device resets its channels. Observing all
        // domain updates here used to erase an independent pair override
        // when the device started inheriting again.
        let choice = Binding(get: { id.wrappedValue }, set: { next in
            guard id.wrappedValue != next else { return }
            id.wrappedValue = next
            pair.wrappedValue = 0
        })
        Picker(title + " device", selection: choice) {
            Text("Follow Mac output").tag("")
            if disconnected { Text("Disconnected device").tag(id.wrappedValue) }
            ForEach(outputs) { Text($0.name).tag($0.id) }
        }.settingIdentifier(monitoring ? "monitorDevice" : "playbackDevice")
            .onChange(of: id.wrappedValue) { stopTest() }
        Picker(title + " channels", selection: pair) {
            Text("Device layout").tag(0)
            if pair.wrappedValue > 0, !availablePairs.contains(pair.wrappedValue) {
                Text("Saved pair starting at channel \(pair.wrappedValue)").tag(pair.wrappedValue)
            }
            ForEach(availablePairs, id: \.self) { i in Text("\(i) and \(i + 1)").tag(i) }
        }.disabled(disconnected)
            .settingIdentifier(monitoring ? "monitorPair" : "playbackPair")
            .onChange(of: pair.wrappedValue) { stopTest() }
    }

    @ViewBuilder private func confirmation(for device: OutputDevice, pair: Int) -> some View {
        let choice = EquipmentRole.Binding(uid: device.id, first: pair)
        let current = EquipmentRole.bindings(local).verifiedMonitor == choice
        Toggle("Allow live inputs on this output and channel pair", isOn: Binding(get: { current }, set: { enabled in
            var settings = EquipmentRole.bindings(local)
            settings.verifiedMonitor = enabled ? choice : nil
            if let data = try? JSONEncoder().encode(settings) { local.set(data, forKey: EquipmentRole.localKey) }
            refresh = UUID()
        }))
        .accessibilityIdentifier("equipment.verify")
        Text("Check both sides with headphones first. This Mac remembers one confirmed output. Leave track monitoring off if your interface already returns the input.")
            .font(.callout).foregroundStyle(.secondary)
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
