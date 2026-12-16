import SwiftUI

struct TransportControls: View {
    let session: EditorSession
    var vertical = false
    var showsPosition = true
    var compact = false
    @AppStorage("recordButtonDictation") private var useDictation = false
    @AppStorage("showMeter") private var showMeter = true
    private var display = EditorDisplay()
    // Transport layouts reuse the same controls, with label visibility chosen for the
    // current size and display preferences.
    private var showsLabels: Bool { display.showsTransportLabels(compact: compact) }

    var body: some View {
        Group {
            if vertical {
                VStack(alignment: .leading, spacing: 8) {
                    buttons(.adaptive)
                    indicators
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        buttons(.single)
                        if showsPosition { readout }
                        meter()
                    }.fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 12) {
                        buttons(.double)
                        indicators
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) {
                        buttons(.adaptive)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) {
                                if showsPosition { readout }
                                meter(horizontal: !showsPosition)
                            }.fixedSize(horizontal: true, vertical: false)
                            indicators
                        }
                    }
                }
            }
        }
        .controlSize(compact ? .regular : display.controlSize)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transport controls")
        .accessibilityIdentifier("editor.transportControls")
    }

    private func buttons(_ layout: EditorTransportLayout) -> some View {
        EditorTransportButtons(target: .waveform(session), layout: layout,
                               showsLabels: showsLabels, compact: compact) { recordButton }
    }

    private var recordButton: some View {
        let command: EditorCommand = useDictation ? .recordDictation : .record
        let enabled = session.canPerform(command)
        return Button(command.title, systemImage: "record.circle") { session.perform(command) }
            .disabled(!enabled)
            .labelStyle(EditorTransportLabel(showTitle: showsLabels))
            .foregroundStyle(enabled ? Color.red : .primary)
            .helpTag(command.helpTagText)
            .accessibilityInputLabels(["Record"])
    }

    private var indicators: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsPosition { readout }
            meter()
        }
    }

    private var readout: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.dictation.active ? "Recording position" : "Playhead")
                .font(display.font).foregroundStyle(.secondary)
            Text(EditorTime.string(frame: session.dictation.active ? session.dictation.frame : session.position, rate: session.clip.sampleRate))
                .font(display.enlarged ? display.timeFont.weight(.semibold) : .body.monospacedDigit())
                .accessibilityIdentifier("playheadPosition")
        }.fixedSize()
    }

    @ViewBuilder private func meter(horizontal: Bool = false) -> some View {
        if showMeter {
            // Use input peaks during dictation and source levels otherwise. The shared meter
            // view keeps the spoken peak representation consistent between them.
            if session.dictation.active {
                RecordingInputPeakView(peak: session.dictation.peak, meters: session.dictation.meters, compact: true)
                    .frame(width: display.numericMeters ? 172 : 128)
            } else { SourceMeter(session: session, horizontal: horizontal) }
        }
    }

}

private struct SourceMeter: View {
    let session: EditorSession
    let horizontal: Bool
    @AppStorage("meterStyle") private var style = "peak"
    private var display = EditorDisplay()

    var body: some View {
        let channels = session.selectedChannels
        let rowHeight: CGFloat = display.enlarged ? display.textSize.rulerHeight - 16 : 15
        let width: CGFloat = display.numericMeters ? 192 : 148
        Group {
            if horizontal && channels.count == 2 {
                HStack(spacing: 12) {
                    ForEach(channels, id: \.self) { channel in
                        channelMeter(channel).frame(width: width, height: rowHeight)
                    }
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(channels, id: \.self) { channel in
                            channelMeter(channel).frame(height: rowHeight)
                        }
                    }
                }
                .frame(width: width, height: CGFloat(min(display.enlarged ? 2 : 4, channels.count)) * rowHeight)
            }
        }
        .contextMenu {
            Picker("Meter", selection: $style) {
                ForEach(MeterProfile.Style.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }
            Button("Reset Peak Hold") { session.perform(.resetMeterPeaks) }
                .helpTag(EditorCommand.resetMeterPeaks.helpTagText)
                .disabled(!session.canPerform(.resetMeterPeaks))
        }
        .accessibilityActions {
            if session.canPerform(.resetMeterPeaks) {
                Button("Reset peak hold") { session.perform(.resetMeterPeaks) }
            }
        }
    }

    private func channelMeter(_ channel: Int) -> some View {
        let level = session.meter.levels.first { $0.channel == channel }
        let held = session.meter.held[channel]
        let canReset = held != nil && session.canPerform(.resetMeterPeaks)
        let reset = {
            guard session.canPerform(.resetMeterPeaks) else { return }
            session.meter.reset(channel: channel)
        }
        let label = "Reset Source Channel \(channel + 1) Hold"
        return HStack(spacing: 3) {
            EditorPeakMeter(name: "Source channel \(channel + 1)", shortName: "S\(channel + 1)",
                            current: level?.value ?? 0, held: held?.peak ?? 0, profile: session.meter.profile,
                            liveOverload: (level?.peak ?? 0) >= 1, heldOverload: held?.clipped)
                .accessibilityActions {
                    if canReset { Button("Reset Channel Hold", action: reset) }
                }
            MeterHoldResetButton(label: label, identifier: "meter.reset.source.\(channel)", enabled: canReset, action: reset)
        }
        .contextMenu {
            Button("Reset Channel Hold", action: reset)
                .disabled(!canReset)
            Picker("Meter", selection: $style) {
                ForEach(MeterProfile.Style.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }
            Button("Reset Peak Hold") { session.perform(.resetMeterPeaks) }
                .disabled(!session.canPerform(.resetMeterPeaks))
        }
    }
}
