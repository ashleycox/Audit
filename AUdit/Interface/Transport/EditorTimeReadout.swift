import SwiftUI

/// Both editors present the same four clocks. Drop the optional duration
/// first, then stack values instead of hiding a selection boundary or length.
struct EditorTimeReadout: View {
    let target: SelectionEndsTarget
    let showsDuration: Bool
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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if showsDuration {
                HStack(spacing: 12) {
                    position
                    boundaries(stacked: false)
                    activeSlot(compact: false)
                    Spacer(minLength: 0)
                    Text("Duration  \(time(target.frames))").foregroundStyle(.secondary)
                }.fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 12) { position; boundaries(stacked: false); activeSlot(compact: true) }.fixedSize()
            VStack(alignment: .leading, spacing: 3) { positionAndSlot; boundaries(stacked: false) }.fixedSize()
            VStack(alignment: .leading, spacing: 2) { positionAndSlot; boundaries(stacked: false, compact: true) }.fixedSize()
            VStack(alignment: .leading, spacing: 2) { positionAndSlot; boundaries(stacked: true) }
        }
        .font(display.timeFont)
    }

    private var positionAndSlot: some View {
        HStack(spacing: 10) { position; activeSlot(compact: true) }
    }

    @ViewBuilder private func activeSlot(compact: Bool) -> some View {
        if let slot = AudioClipboard.shared.reference.activeSlot {
            Button { target.perform(.audioClipboards) } label: {
                if compact { Label(String(slot.id), systemImage: "doc.on.clipboard") }
                else { Text("Slot " + String(slot.id) + " · " + slot.formatSummary) }
            }
            .disabled(!target.canPerform(.audioClipboards))
            .buttonStyle(.plain).helpTag(slot.slotSummary)
            .accessibilityLabel("Audio Clipboards").accessibilityValue(slot.slotSummary)
            .accessibilityIdentifier(EditorCommand.audioClipboards.rawValue)
        }
    }

    private var position: some View {
        let clock = transport
        return HStack(spacing: 8) {
            Text(clock.state).fontWeight(.medium).lineLimit(1).accessibilityIdentifier("transportState")
            Text(time(clock.frame)).fixedSize()
                .accessibilityLabel(clock.recording ? "Recording position" : "Playhead")
                .accessibilityValue(time(clock.frame))
                .accessibilityIdentifier("playheadPosition")
                .helpTag("Playhead position")
        }
    }

    private func boundaries(stacked: Bool, compact: Bool = false) -> some View {
        let span = target.selection
        let start = time(span.lowerBound)
        let end = time(span.upperBound)
        let length = time(span.count)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 12))
        let project: Bool
        if case .project = target { project = true } else { project = false }
        return Button { target.perform(.setSelection) } label: {
            layout {
                Text(compact ? "[ \(start)" : "Start \(start)").fixedSize()
                Text(compact ? "\(end) ]" : "Finish \(end)").fixedSize()
                Text("Length \(length)").fixedSize()
            }.contentShape(Rectangle())
        }
        .disabled(!target.canPerform(.setSelection))
        .buttonStyle(.plain)
        .accessibilityLabel(project ? "Edit selected time range" : "Edit selection")
        .accessibilityValue("Start \(start), finish \(end), length \(length). Frames \(span.lowerBound) to \(span.upperBound).")
        // Keep the names saved with older shortcut layouts.
        .accessibilityIdentifier(project ? "Edit selected time range" : "selectionReadout")
        .helpTag("Set the start and finish of the selection.")
    }
}
