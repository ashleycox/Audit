import AppKit
import CoreAudio
import SwiftUI

/// A utility panel follows the editing document. Becoming key itself must
/// never turn a project-specific listening change into an application edit.
@MainActor @Observable final class PlaybackInspector {
    private(set) var name = "AUdit"
    private(set) var defaults: UserDefaults
    private(set) weak var project: ProjectPreferences?
    private let application: UserDefaults
    private var revision = 0
    @ObservationIgnored private var preferenceObserver: NSObjectProtocol?
    @ObservationIgnored private var nameObservation: NSKeyValueObservation?
    @ObservationIgnored private weak var document: NSDocument?
    private(set) var devices: [OutputDevice] = []
    private(set) var system: AudioDeviceID = 0
    private(set) var problem: String?
    private(set) var loading = true
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    private let watchesDevices: Bool

    init(application: UserDefaults = .standard, watchesDevices: Bool = true) {
        self.application = application
        defaults = application
        self.watchesDevices = watchesDevices
        preferenceObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision += 1 }
        }
    }

    func follow(_ document: NSDocument?) {
        nameObservation = nil
        self.document = document
        select(document?.activeTimeline?.preferences, name: document?.displayName ?? "AUdit")
        nameObservation = document?.observe(\.displayName, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let document = self.document else { return }
                self.name = document.displayName
            }
        }
    }

    func select(_ project: ProjectPreferences?, name: String) {
        self.project = project
        defaults = project?.defaults ?? application
        self.name = name
        revision += 1
    }

    var mode: PlaybackChannelMode {
        get {
            _ = revision
            return PlaybackChannelMode(rawValue: defaults.integer(forKey: PlaybackChannelMode.key)) ?? .stereo
        }
        set {
            defaults.set(newValue.rawValue, forKey: PlaybackChannelMode.key)
            if defaults === UserDefaults.standard { PlaybackOutput.shared.refreshChannelMode() }
        }
    }

    var overridden: Bool {
        _ = revision
        return project?.overrides(key: PlaybackChannelMode.key) == true
    }

    func inherit() {
        guard project != nil else { return }
        defaults.removeObject(forKey: PlaybackChannelMode.key)
    }

    var requested: String {
        _ = revision
        if let problem { return problem }
        if loading { return "Checking outputs…" }
        return OutputRouting.Request(defaults: defaults).description(devices: devices, system: system)
    }

    func connected(_ routes: [OutputRouting.Route]) -> String {
        var names: [String] = []
        for route in routes {
            let device = devices.first { $0.device == route.device }
            let description = (device?.name ?? "Disconnected output") + " · " + route.channels
            if !names.contains(description) { names.append(description) }
        }
        return names.joined(separator: ", ")
    }

    func update(_ devices: [OutputDevice], system: AudioDeviceID) {
        self.devices = devices
        self.system = system
        loading = false
        problem = nil
    }

    /// HAL delivers notifications on the main queue. Query the device
    /// list separately, away from playback and UI callbacks.
    func start() {
        guard watchesDevices, listener == nil else { return }
        let changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.reload() }
        }
        listener = changed
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = CaptureHardware.address(selector)
            AudioObjectAddPropertyListenerBlock(CaptureHardware.system, &address, .main, changed)
        }
        reload()
    }

    func stop() {
        refresh?.cancel()
        guard let listener else { return }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = CaptureHardware.address(selector)
            AudioObjectRemovePropertyListenerBlock(CaptureHardware.system, &address, .main, listener)
        }
        self.listener = nil
    }

    private func reload() {
        refresh?.cancel()
        refresh = Task { [weak self] in
            do {
                let inventory = try await DeviceSettings.loadInventory()
                guard !Task.isCancelled else { return }
                self?.update(inventory.0, system: inventory.1)
            } catch {
                if !Task.isCancelled { self?.problem = error.localizedDescription }
            }
        }
    }

    isolated deinit {
        if let preferenceObserver { NotificationCenter.default.removeObserver(preferenceObserver) }
        stop()
    }
}

struct PlaybackOutputControls: View {
    @Bindable var inspector: PlaybackInspector
    private let output: PlaybackOutput

    init(inspector: PlaybackInspector = PlaybackInspector(), output: PlaybackOutput = .shared) {
        self.inspector = inspector
        self.output = output
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Next playback", value: inspector.requested)
                let routes = output.activeRoutes(for: inspector.defaults)
                if !routes.isEmpty { LabeledContent("Playing through", value: inspector.connected(routes)) }
                PlaybackChannelModePicker(selection: $inspector.mode)
                if inspector.project != nil {
                    LabeledContent(inspector.overridden ? "Set in this project" : "Uses AUdit Settings") {
                        Button("Use AUdit Setting") { inspector.inherit() }
                            .disabled(!inspector.overridden).accessibilityIdentifier("playbackOutput.inherit")
                    }
                }
            } header: {
                Text(inspector.name).lineLimit(1).truncationMode(.middle)
            }
            Section("All documents on this Mac") {
                // Changing one output level goes through the shared route with the other level
                // preserved. These controls affect monitoring of playback, independent of the
                // edited samples.
                Slider(value: Binding(get: { output.volume }, set: { output.set(volume: $0, balance: output.balance) }), in: 0...1) {
                    Text("Playback volume")
                }.accessibilityValue(output.volume.formatted(.percent)).accessibilityIdentifier("playbackOutput.volume")
                    .helpTag("Set the listening volume for playback.")
                Slider(value: Binding(get: { output.balance }, set: { output.set(volume: output.volume, balance: $0) }), in: -1...1) {
                    Text("Left/right balance")
                }.accessibilityValue(output.balance == 0 ? "Centre" : "\(abs(output.balance).formatted(.percent)) \(output.balance < 0 ? "left" : "right")")
                    .accessibilityIdentifier("playbackOutput.balance").helpTag("Shift playback towards the left or right output.")
                HStack {
                    Button("Reset Volume and Balance") { output.set(volume: 1, balance: 0) }
                        .accessibilityLabel("Restore Full Volume and Centre Balance")
                        .accessibilityIdentifier("playbackOutput.resetLevels")
                        .helpTag("Set playback volume to full and balance to centre.")
                    Button("Reset Listening") {
                        // Change the current document's mode only if needed. A neutral
                        // project that follows the app must continue to inherit it.
                        if inspector.mode != .stereo { inspector.mode = .stereo }
                        output.set(volume: 1, balance: 0)
                    }
                    .accessibilityLabel("Restore Stereo, Full Volume and Centre Balance")
                    .accessibilityIdentifier("playbackOutput.neutral")
                    .helpTag("Restore stereo for this document, full playback volume and centre balance for all documents.")
                }
            }
            Text("Listening only. Master meters and exports follow the mix.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.formStyle(.grouped).frame(minWidth: 480, minHeight: 398)
            .shortcutScope("Playback Output")
            .onAppear { inspector.start() }
            .onDisappear { inspector.stop() }
    }
}

struct PlaybackChannelModePicker: View {
    @Binding var selection: PlaybackChannelMode

    var body: some View {
        Picker("Playback channel mode", selection: $selection) {
            ForEach(PlaybackChannelMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .accessibilityIdentifier(PlaybackChannelMode.key)
        .helpTag("Set how the playback output routes stereo audio. Keep each side separate, mix both, or send one side to both outputs.")
    }
}
