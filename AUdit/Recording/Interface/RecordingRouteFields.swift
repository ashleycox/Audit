import CoreAudio
import SwiftUI

struct RecordingRouteFields: View {
    @Binding var route: RecordingRoute?
    @Binding var error: String?
    var prefersMicrophone = false
    var chooseAutomatically = true
    var preserveUnavailable = false
    var roles: [InputChoice] = []
    var allowsMultichannel = false
    var loadSources: @Sendable () async throws -> ([InputChoice], CaptureSource?) = inventory
    var didLoad: () -> Void = {}
    @State private var choices = [InputChoice]()
    private var selected: InputChoice? { choices.first { $0.id == route?.source } }

    /// Preserve the existing two-channel chooser in dictation, Quick
    /// Recording and waveform preferences. A new project track uses the
    /// same channel picker and span editor as Set Up Recording.
    @ViewBuilder private var fields: some View {
        if allowsMultichannel {
            RecordingInputFields(route: Binding(get: { route }, set: {
                error = nil
                route = $0
            }), choices: choices, allowsMultichannel: true, projectDefaults: true)
        } else {
            stereoFields
        }
    }

    private var stereoFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Input", selection: Binding(get: { route?.source }, set: { source in
                error = nil
                route = source.map { RecordingRoute(source: $0, firstChannel: 0, channels: 1) }
            })) {
                Text("Choose an input").tag(Optional<CaptureSource>.none)
                if let source = route?.source, !choices.contains(where: { $0.id == source }) {
                    Text("Unavailable input").tag(Optional(source))
                }
                ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
            }
            if let selected, let current = route {
                Picker("First channel", selection: Binding(get: { current.firstChannel }, set: {
                    error = nil
                    route = RecordingRoute(source: selected.id, firstChannel: $0, channels: min(2, max(1, current.channels), selected.channels - $0))
                })) {
                    if !(0..<selected.channels).contains(current.firstChannel) {
                        Text("Unavailable channel").tag(current.firstChannel)
                    }
                    ForEach(0..<selected.channels, id: \.self) { Text("Channel \($0 + 1)").tag($0) }
                }
                if current.firstChannel >= 0, current.firstChannel < selected.channels - 1 {
                    Toggle("Record stereo pair", isOn: Binding(get: { current.channels == 2 }, set: {
                        error = nil
                        route = RecordingRoute(source: selected.id, firstChannel: current.firstChannel, channels: $0 ? 2 : 1)
                    }))
                }
            }
        }
    }

    var body: some View {
        fields.task {
            do {
                let (sources, microphone) = try await loadSources()
                try Task.checkCancellation()
                defer { didLoad() }
                choices = roles + sources.filter { $0.channels > 0 }
                if let current = route, let choice = choices.first(where: { $0.id == current.source }),
                   current.isAvailable(in: choice),
                   allowsMultichannel ? current.validProjectConfiguration : current.validConfiguration {
                    if preserveUnavailable { error = nil }
                    return
                }
                if let current = route {
                    if let choice = choices.first(where: { $0.id == current.source }) {
                        error = "The saved channel is unavailable on " + choice.name + ". Choose an available channel."
                    } else {
                        error = "The saved input is unavailable. Reconnect it or choose another input."
                    }
                    // A preset editor may retain an unavailable saved route so it can show the
                    // problem. A live input picker clears it and requires an available choice.
                    if !preserveUnavailable { route = nil }
                    return
                }
                guard chooseAutomatically else { return }
                let initial = prefersMicrophone ? choices.first(where: { $0.id == microphone }) ?? choices.first : choices.first
                route = initial.map { RecordingRoute(source: $0.id, firstChannel: 0, channels: 1) }
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    @concurrent static func inventory() async throws -> ([InputChoice], CaptureSource?) {
        let sources = try CaptureHardware.sources()
        let device = try? CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultInputDevice)
        let uid = device.flatMap { try? CaptureHardware.string($0, kAudioDevicePropertyDeviceUID) }
        return (sources, uid.map(CaptureSource.device))
    }
}
