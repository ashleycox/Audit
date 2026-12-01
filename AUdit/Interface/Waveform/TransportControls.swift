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
                    controls
                    indicators
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        controlRow
                        if showsPosition { readout }
                        meter()
                    }.fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 12) {
                        twoRowControls
                        indicators
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) {
                        controls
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

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            controlRow.fixedSize()
            twoRowControls.fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) { windButton(.rewind); playButton }
                HStack(spacing: 4) { button(.stop, symbol: "stop.fill"); windButton(.fastForward) }
                recordButton
            }
        }
    }

    private var twoRowControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) { windButton(.rewind); playButton; button(.stop, symbol: "stop.fill") }
            HStack(spacing: 4) { windButton(.fastForward); recordButton }
        }
    }

    private var controlRow: some View {
        HStack(spacing: 4) {
            windButton(.rewind)
            playButton
            button(.stop, symbol: "stop.fill")
            windButton(.fastForward)
            recordButton
        }
    }

    private var playButton: some View {
        // Winding shares the playback state that offers Pause. The control still invokes the
        // same play/pause command under either label.
        let isPlaying = ["Playing", "Rewinding", "Fast-forwarding"].contains(session.transportLabel)
        return button(.playPause, symbol: isPlaying ? "pause.fill" : "play.fill", title: isPlaying ? "Pause" : "Play")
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
                EditorPeakMeter(name: "Recording input peak", current: session.dictation.peak, held: session.dictation.peak)
                    .frame(width: display.numericMeters ? 172 : 128)
            } else { SourceMeter(session: session, horizontal: horizontal) }
        }
    }

    private func windButton(_ command: EditorCommand) -> some View {
        WindingButton(command, paused: session.transportLabel == "Paused", winding: session.pausedWinding, showsTitle: showsLabels,
                      perform: { session.perform(command, inputEvent: $0) }).disabled(!session.canPerform(command))
    }

    private func button(_ command: EditorCommand, symbol: String, title: String? = nil) -> some View {
        Button(title ?? command.title, systemImage: symbol) { session.perform(command) }
            .labelStyle(EditorTransportLabel(showTitle: showsLabels))
            .accessibilityLabel(command.title)
            .accessibilityIdentifier(command == .playPause ? "play.fill" : symbol)
            .accessibilityInputLabels(command == .playPause ? ["Play or Pause", "Play", "Pause"] : [command.title])
            .helpTag(command.helpTagText)
            .disabled(!session.canPerform(command))
    }
}

private struct SourceMeter: View {
    let session: EditorSession
    let horizontal: Bool
    @AppStorage("meterFloor") private var floor = -60
    @AppStorage("meterStyle") private var style = "peak"
    private var display = EditorDisplay()

    var body: some View {
        let channels = session.selectedChannels
        let rowHeight: CGFloat = display.enlarged ? display.textSize.rulerHeight - 16 : 15
        let width: CGFloat = display.numericMeters ? 172 : 128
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
            Picker("Meter", selection: $style) { Text("Peak").tag("peak"); Text("RMS").tag("rms") }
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
        let current = (style == "rms" ? level?.rms : level?.peak) ?? 0
        let peak = session.meter.held[channel]?.peak ?? 0
        return EditorPeakMeter(name: "Source channel \(channel + 1)", shortName: "\(channel + 1)",
                               current: current, held: peak, floor: floor)
    }
}
