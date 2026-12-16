import SwiftUI

struct BlendMarkerSheet: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var marker: BlendMarker
    @State private var seconds: Double
    @State private var equalPower = true

    init(session: EditorSession) {
        self.session = session
        let start = BlendMarker.start.limit(in: session.selection, length: session.clip.frameCount)
        let marker: BlendMarker = start > 0 ? .start : .finish
        _marker = State(initialValue: marker)
        let available = marker.limit(in: session.selection, length: session.clip.frameCount)
        let preferences = FadeDefaults(defaults: session.defaults)
        let requested = max(1, Int((session.clip.sampleRate * preferences.bracketOverlap).rounded()))
        _seconds = State(initialValue: Double(preferences.shorten ? min(available, requested) : requested) / session.clip.sampleRate)
        _equalPower = State(initialValue: preferences.bracketPower)
    }

    private var available: Int { marker.limit(in: session.selection, length: session.clip.frameCount) }
    private var frames: Int? {
        // Convert duration at the document rate and require a nonzero frame count that fits
        // the available overlap.
        guard let frames = Int(exactly: (seconds * session.clip.sampleRate).rounded()), frames > 0, frames <= available else { return nil }
        return frames
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Blend at Bracket").font(.headline)
            Form {
                Picker("Marker", selection: $marker) {
                    ForEach(BlendMarker.allCases.filter {
                        $0.limit(in: session.selection, length: session.clip.frameCount) > 0 && ($0 == .start || !session.selection.isEmpty)
                    }) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("blend.marker")
                TextField("Overlap in seconds", value: $seconds, format: .number.precision(.fractionLength(0...9)))
                    .accessibilityIdentifier("blend.duration")
                LabeledContent("Maximum overlap", value: "\((Double(available) / session.clip.sampleRate).formatted(.number.precision(.fractionLength(0...9)))) s")
                Picker("Fade curve", selection: $equalPower) {
                    Text("Equal power").tag(true)
                    Text("Equal gain").tag(false)
                }.accessibilityIdentifier("blend.curve")
            }
            if frames == nil {
                Text("Enter at least one frame and stay within the maximum overlap.")
            } else if frames == available, (seconds < FadeDefaults(defaults: session.defaults).bracketOverlap) {
                Text("Overlap shortened to fit the audio beside the bracket.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let frames else { return }
                    session.blendMarkers(marker, frames: frames, equalPower: equalPower)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(frames == nil)
            }
        }.padding(20).frame(minWidth: 360)
    }
}
