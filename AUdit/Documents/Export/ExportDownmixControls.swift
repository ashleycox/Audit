import AudioToolbox
import SwiftUI

struct DownmixInput {
    let clip: AudioClip
    let range: Range<Int>
    let channels: [Int]

    func sampleNames() -> [String] {
        // A source may lack a speaker layout. Channel numbers still identify channels for the
        // routing controls in that case.
        let labels = StereoDownmix.labels(clip)
        return channels.map { index in
            let name = "Channel \(index + 1)"
            guard let labels, let speaker = StereoDownmix.speakerName(labels[index]) else { return name }
            return name + " · " + speaker
        }
    }

    @concurrent func audition(_ options: EncoderSettings) async throws -> AudioClip {
        let end = range.lowerBound + min(range.count, Int(clip.sampleRate * 8))
        let portion = try clip.sliced(range.lowerBound..<end).selectingChannels(channels)
        return try options.prepare(portion)
    }
}

struct ExportDownmixControls: View {
    let options: MultipleExportOptions
    let codec: AudioEncoding

    var body: some View {
        if case .waveform(let clip, let range, let channels) = options.source,
           let settings = options.settings[codec], settings.channels == 2, clip.channelCount >= 2 {
            let selection = options.scope == .marked || options.interval.time == .brackets
            let indices = selection ? channels : Array(0..<clip.channelCount)
            if indices.count >= 2 {
                let first = try? options.source.items(scope: options.scope, documentName: options.name, interval: options.interval).first
                if let first {
                    DownmixFields(input: .init(clip: clip, range: first.range ?? (selection ? range : 0..<clip.frameCount), channels: indices),
                                  settings: Binding(get: { options.settings[codec] ?? settings }, set: { options.settings[codec] = $0 }),
                                  playback: options.previewPlayback)
                        .id(codec)
                }
            }
        }
    }
}

struct DownmixFields: View {
    let input: DownmixInput
    @Binding var settings: EncoderSettings
    let playback: ExportPreviewPlayback

    private var labels: [AudioChannelLabel]? {
        StereoDownmix.labels(input.clip).map { all in input.channels.map { all[$0] } }
    }

    private var automatic: [StereoRoute] {
        guard let mix = try? StereoDownmix(channels: input.channels.count, labels: labels) else { return [] }
        return mix.weights.map { left, right in
            switch (left > 0, right > 0) {
            case (true, true): .both
            case (true, false): .left
            case (false, true): .right
            case (false, false): .off
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Assign input channels manually", isOn: Binding(get: { settings.stereoRouting != nil }, set: { enabled in
                settings.stereoRouting = enabled ? automatic : nil
            })).accessibilityIdentifier("downmix.manual")
            if let routes = settings.stereoRouting, routes.count == input.channels.count {
                let names = input.sampleNames()
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(routes.indices, id: \.self) { index in
                        GridRow {
                            Text(names[index]).accessibilityHidden(true)
                            Picker(names[index], selection: Binding(get: { settings.stereoRouting?[safeRoute: index] ?? .off }, set: { value in
                                if settings.stereoRouting?.indices.contains(index) == true { settings.stereoRouting?[index] = value }
                            })) {
                                ForEach(StereoRoute.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().accessibilityLabel(names[index])
                                .accessibilityIdentifier("downmix.channel.\(input.channels[index] + 1)")
                        }
                    }
                }
            } else {
                Text(labels == nil ? "Unlabelled inputs alternate left and right." :
                        (labels?.contains(kAudioChannelLabel_LFEScreen) == true ? "Uses the source speaker positions. The low-frequency effects channel is omitted." : "Uses the source speaker positions."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button(playback.mode != .downmix ? (input.channels.count == 2 ? "Audition Stereo Routing" : "Audition Stereo Downmix") : "Stop Downmix Audition") {
                if playback.mode == .downmix { playback.stop() }
                else { playback.playDownmix(input, settings: settings) }
            }.disabled(input.range.isEmpty).accessibilityIdentifier("downmix.audition")
            if let error = playback.downmixError { Text(error).foregroundStyle(.red) }
        }.onChange(of: settings) { playback.resetDownmix() }
            .onChange(of: input.range) { playback.resetDownmix() }
            .onChange(of: input.channels) { playback.resetDownmix() }
            .onDisappear { playback.resetDownmix() }
    }
}

private extension Array where Element == StereoRoute {
    subscript(safeRoute index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
