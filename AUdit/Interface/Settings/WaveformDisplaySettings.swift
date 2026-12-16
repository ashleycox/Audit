import SwiftUI

struct WaveformDisplaySettings: View {
    @AppStorage("ruler.secondary") private var second = "off"
    @AppStorage("ruler.origin") private var primaryOrigin = RulerOrigin.document
    @AppStorage("ruler.secondOrigin") private var secondOrigin = RulerOrigin.document
    @AppStorage("ruler.rate") private var timecode = "Document"
    @AppStorage("guide.playhead") private var playhead = GuidePattern.solid
    @AppStorage("guide.preview") private var preview = GuidePattern.dashes
    @AppStorage("guide.grid") private var grid = GuidePattern.solid

    var body: some View {
        Section("Rulers and guides") {
            origin("Time ruler origin", $primaryOrigin, key: "ruler.origin")
            Picker("Second ruler", selection: $second) {
                Text("Off").tag("off")
                Text("Minutes and seconds").tag("time")
                Text("Seconds").tag("seconds")
                Text("Sample frames").tag("frames")
                Text("Timecode").tag("timecode")
            }.accessibilityIdentifier("ruler.secondary")
            origin("Second ruler origin", $secondOrigin, key: "ruler.secondOrigin")
                .disabled(second == "off")
            Picker("Timecode display rate", selection: $timecode) {
                Text("Document").tag("Document")
                ForEach(ProgrammeTimecode.Rate.allCases, id: \.self) { Text($0.rawValue + " fps").tag($0.rawValue) }
            }.accessibilityIdentifier("ruler.rate")
            Text("Source counts from the original audio in the selected clip. DF skips timecode labels at most minute boundaries. Changing the display leaves the document clock unchanged.")
                .font(.callout).foregroundStyle(.secondary)
            pattern("Playhead line", $playhead, key: "guide.playhead")
            pattern("Preview line", $preview, key: "guide.preview")
            pattern("Grid lines", $grid, key: "guide.grid")
        }
        SpectrogramDisplaySettings()
    }

    private func origin(_ label: String, _ value: Binding<RulerOrigin>, key: String) -> some View {
        Picker(label, selection: value) {
            ForEach(RulerOrigin.allCases, id: \.self) { Text($0.rawValue) }
        }.accessibilityIdentifier(key)
    }

    private func pattern(_ label: String, _ value: Binding<GuidePattern>, key: String) -> some View {
        Picker(label, selection: value) {
            ForEach(GuidePattern.allCases, id: \.self) { Text($0.rawValue) }
        }.accessibilityIdentifier(key)
    }
}
