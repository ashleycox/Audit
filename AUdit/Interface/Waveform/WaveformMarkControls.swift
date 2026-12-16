import SwiftUI

/// Keep the waveform in view while moving coincident handles by exact
/// sample frames. The fields also work when points are smaller than a pixel.
struct WaveformMarkControls: View {
    let session: EditorSession
    let group: WaveformMarkGroup
    @State private var text = ""

    var body: some View {
        let mark = group.selected
        let frame = Int(text)
        ViewThatFits(in: .horizontal) {
            HStack {
                picker
                tools(mark, frame)
            }.fixedSize()
            VStack(alignment: .leading) {
                picker
                tools(mark, frame)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .onChange(of: mark, initial: true) { _, next in text = String(next.frame) }
        .shortcutScope("Waveform Marks")
    }

    private var picker: some View {
        Picker("Mark", selection: Binding(get: { group.index }, set: { session.navigation.markGroup?.index = $0 })) {
            ForEach(group.marks.indices, id: \.self) { index in Text(group.marks[index].label).tag(index) }
        }
        .labelsHidden().frame(maxWidth: 245)
        .accessibilityIdentifier("waveform.marks.target")
    }

    private func tools(_ mark: WaveformMark, _ frame: Int?) -> some View {
        HStack(spacing: 5) {
            button("Earlier", "minus", "earlier", mark, mark.frame - 1)
            TextField("Frame", text: $text)
                .labelsHidden().monospacedDigit().frame(minWidth: 76, idealWidth: 104, maxWidth: 164)
                .accessibilityIdentifier("waveform.marks.frame")
                .onSubmit { if let frame { session.moveSelectedMark(to: frame) } }
            button("Later", "plus", "later", mark, mark.frame + 1)
            button("Move", "return", "move", mark, frame)
            button("Restore frame \(mark.original)", "arrow.uturn.backward", "restore", mark, mark.original)
            Button("Close", systemImage: "xmark") { session.navigation.markGroup = nil }
                .labelStyle(.iconOnly).accessibilityIdentifier("waveform.marks.close")
        }
    }

    private func button(_ label: String, _ symbol: String, _ key: String, _ mark: WaveformMark, _ frame: Int?) -> some View {
        Button(label, systemImage: symbol) { if let frame { session.moveSelectedMark(to: frame) } }
            .labelStyle(.iconOnly).hoverHelpTag(label).accessibilityIdentifier("waveform.marks." + key)
            .disabled(frame == mark.frame || !(frame.map { session.canMoveMark(mark, to: $0) } ?? false))
    }
}
