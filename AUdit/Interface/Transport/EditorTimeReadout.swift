import SwiftUI

/// Use one status bar in both editors. The reading order stays playhead,
/// duration, selection, then levels. Put the levels beside the first two
/// clocks when a single line would clip the selection.
struct EditorTimeReadout<Meters: View>: View {
    let target: SelectionEndsTarget
    let width: CGFloat
    @ViewBuilder var meters: () -> Meters
    private var display = EditorDisplay()

    private var transport: (state: String, frame: Int, recording: Bool) {
        switch target {
        case .waveform(let session):
            let recording = session.dictation.active
            return (session.transportLabel, recording ? session.dictation.frame : session.position, recording)
        case .project(let session):
            return (session.recording ? "Recording" : session.status, session.position, session.recording)
        }
    }

    private func time(_ frame: Int) -> String { EditorTime.string(frame: frame, rate: target.rate) }

    /// With nothing to play, show the format the user is about to work
    /// in. Keep the active clipboard available for the first paste.
    private var emptyFormat: String? {
        switch target {
        case .waveform(let session) where session.clip.frameCount == 0 && !session.isBusy:
            NewDocumentView.Formats.waveform(session.clip)
        case .project(let session) where session.project.tracks.isEmpty && session.firstRecordingTrack == nil
            && !session.busy && !session.captureStarting && !session.checkingInputs && !session.recording:
            "Multitrack timeline · \(session.rate.formatted()) Hz"
        default: nil
        }
    }

    var body: some View {
        if let emptyFormat {
            HStack {
                Text(emptyFormat).accessibilityIdentifier("editor.emptyFormat")
                Spacer(minLength: 0)
                activeSlot
            }
            .font(display.font)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.background.secondary)
        } else {
            readings
        }
    }

    private var readings: some View {
        let tight = width < (display.enlarged ? 760 : 575)
        let inline = width >= (display.enlarged ? 1350 : 990)
        let layout = inline ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return layout {
            HStack(spacing: 8) {
                let clocks = tight ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 16))
                clocks {
                    position
                    // Grouped minute counts (1,440:00.000 for a day)
                    // can push the meter reset button outside a small
                    // editor. Let just this secondary clock fit the space.
                    Text("Duration  \(time(target.frames))").foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .accessibilityIdentifier("editor.duration")
                }
                // A stacked selection can straddle the Details button.
                // Keep both boundaries and the length together after
                // the clocks, followed by Details and the active slot.
                .accessibilitySortPriority(2)
                if !inline {
                    Spacer(minLength: 0)
                    levels
                }
            }
            HStack(spacing: tight ? 4 : 10) {
                selection.accessibilitySortPriority(1)
                if hasContent {
                    selectionDetails(abbreviated: tight)
                }
                activeSlot
                Spacer(minLength: 0)
            }
            if inline { levels }
        }
        .font(display.timeFont)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time, selection and levels")
        .accessibilityIdentifier("editor.timeReadout")
    }

    /// Left and right readings straddle the clock baseline in a wide
    /// window. In a narrow window both sit above the selection. Keep
    /// them together after the clocks and selection at either size.
    private var levels: some View {
        meters().accessibilitySortPriority(-1)
    }

    @ViewBuilder private var activeSlot: some View {
        if let slot = AudioClipboard.shared.reference.activeSlot {
            Button { target.perform(.audioClipboards) } label: {
                Label(String(slot.id), systemImage: "doc.on.clipboard")
            }
            .disabled(!target.canPerform(.audioClipboards))
            .buttonStyle(.plain).hoverHelpTag(slot.slotSummary)
            .accessibilityLabel("Audio Clipboards").accessibilityValue(slot.slotSummary)
            .accessibilityIdentifier(EditorCommand.audioClipboards.rawValue)
        }
    }

    private var position: some View {
        let clock = transport
        return HStack(spacing: 6) {
            Text(clock.state).fontWeight(.medium).lineLimit(1).accessibilityIdentifier("transportState")
            Text(time(clock.frame)).fixedSize()
                .accessibilityLabel(clock.recording ? "Recording position" : "Playhead")
                .accessibilityValue(time(clock.frame))
                .accessibilityIdentifier("playheadPosition")
        }
    }

    private var hasContent: Bool {
        if case .project(let session) = target { return !session.project.tracks.isEmpty }
        return target.frames > 0
    }

    private var project: Bool {
        if case .project = target { return true }
        return false
    }

    private func selectionDetails(abbreviated: Bool) -> some View {
        Button { target.perform(.selectionDetails) } label: {
            Label(abbreviated ? "Selection Details" : target.targetDescription, systemImage: "info.circle")
                .labelStyle(EditorTransportLabel(showTitle: !abbreviated))
                .lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Selection Details")
        .accessibilityValue(target.targetDescription)
        .accessibilityIdentifier("editTarget.show")
        .disabled(!target.canPerform(.selectionDetails))
        // Keep the full target in the hover tooltip for the compact
        // button. Its accessible label and value already supply both parts.
        .hoverHelpTag("Selection Details · " + target.targetDescription)
    }

    /// The editable range and its measured length have separate actions.
    /// A point can differ from the playhead. Avoid two identical times and
    /// a redundant zero-length button in that case.
    private var selection: some View {
        let span = target.selection
        let start = time(span.lowerBound)
        let end = time(span.upperBound)
        let length = time(span.count)
        let stacked = width < (display.enlarged ? 690 : 460)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button { target.perform(.setSelection) } label: {
                if span.isEmpty {
                    Text(target.frames == 0 ? "No selection" : "Selection at \(start)").fixedSize()
                } else {
                    ViewThatFits(in: .horizontal) {
                        Text("Start \(start)  Finish \(end)").fixedSize()
                        Text("\(start) – \(end)").fixedSize()
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Start \(start)")
                            Text("Finish \(end)")
                        }.fixedSize()
                    }
                }
            }
            .disabled(!target.canPerform(.setSelection))
            .accessibilityLabel(project ? "Edit selected time range" : "Edit selection")
            .accessibilityValue(span.isEmpty
                ? (target.frames == 0 ? "No selection" : "Selection at \(start), frame \(span.lowerBound).")
                : "Start \(start), finish \(end). Frames \(span.lowerBound) to \(span.upperBound).")
            .accessibilityIdentifier(project ? "Edit selected time range" : "selectionReadout")
            .helpTag("Set the start and finish of the selection.")
            .accessibilityHidden(!hasContent && !target.canPerform(.setSelection))

            if !span.isEmpty {
                Button { target.perform(.readLength) } label: {
                    Text("Length \(length)").fixedSize()
                }
                .disabled(!target.canPerform(.readLength))
                .accessibilityLabel("Selection length")
                .accessibilityValue("\(length), \(span.count) frames")
                .accessibilityIdentifier(EditorCommand.readLength.rawValue)
                .hoverHelpTag("\(span.count.formatted()) frames · " + EditorCommand.readLength.title)
            }
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
    }
}
