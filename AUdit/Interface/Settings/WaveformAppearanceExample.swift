import SwiftUI

/// Use the plot's actual colours and bracket renderer. A short synthetic
/// trace avoids creating a session, transport, undo stack or waveform cache.
struct WaveformAppearanceExample: View {
    @AppStorage("waveformColour") private var wave = WaveColour.jade
    @AppStorage("selectionColour") private var selection = WaveColour.blue
    @AppStorage("markerColour") private var start = WaveColour.blue
    @AppStorage("finishMarkerColour") private var finish = "same"
    @AppStorage("markerWidth") private var thickness = 1
    private var display = EditorDisplay()
    private var end: WaveColour { WaveColour(rawValue: finish) ?? start }
    private var width: Int { max(display.highContrast ? 3 : 1, min(thickness, 4)) }
    private var description: String {
        let brackets = display.highContrast ? "white brackets for high contrast" :
            "\(start.title) start, \(end.title) finish"
        return "\(wave.title) waveform, \(selection.title) selection, \(brackets), \(width) point\(width == 1 ? "" : "s")."
    }

    private static let signal: [CGFloat] = (0...512).map { index in
        let phase = Double(index) / 512 * .pi
        return 0.38 * sin(24 * phase + 3 * sin(10 * phase)) * (0.75 - 0.25 * cos(9 * phase))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let lower = size.width * 0.26, upper = size.width * 0.72
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.065, green: 0.085, blue: 0.11)))
                context.fill(Path(CGRect(x: lower, y: 0, width: upper - lower, height: size.height)),
                             with: .color(selection.color.opacity(display.highContrast ? 0.38 : 0.17)))
                var trace = Path()
                for (index, value) in Self.signal.enumerated() {
                    let point = CGPoint(x: CGFloat(index) * size.width / 512, y: (0.5 - value) * size.height)
                    if index == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
                }
                context.stroke(trace, with: .color(wave.color), lineWidth: 1.5)
                for isStart in [true, false] {
                    EditorGuide.bracket(in: context, x: isStart ? lower : upper, top: 3, bottom: size.height - 2,
                                        startsSelection: isStart, width: CGFloat(width) + (isStart ? 0 : 0.5),
                                        ink: display.highContrast ? .white : (isStart ? start : end).color, backing: .black.opacity(0.8))
                }
            }.frame(height: 78).clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
            Text(description).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct WaveformAppearanceSettings: View {
    @AppStorage("waveformColour") private var wave = WaveColour.jade
    @AppStorage("selectionColour") private var selection = WaveColour.blue
    @AppStorage("markerColour") private var marker = WaveColour.blue
    @AppStorage("finishMarkerColour") private var finishColour = "same"
    @AppStorage("markerWidth") private var markerWidth = 1
    @State var showing = false

    var body: some View {
        Section("Waveform and selection") {
            colourPicker("Waveform", selection: $wave).settingIdentifier("waveformColour")
            colourPicker("Selection", selection: $selection).settingIdentifier("selectionColour")
            Picker("Selection bracket thickness", selection: $markerWidth) {
                ForEach([1, 2, 3, 4], id: \.self) { Text($0 == 1 ? "1 point" : "\($0) points").tag($0) }
            }.settingIdentifier("markerWidth")
            colourPicker("Start bracket colour", selection: $marker).accessibilityIdentifier("Selection markers").projectSetting("markerColour")
            Picker("Finish bracket colour", selection: $finishColour) {
                Text("Match start bracket").tag("same")
                ForEach(WaveColour.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }.settingIdentifier("finishMarkerColour")
            Toggle("Show waveform example", isOn: $showing).accessibilityIdentifier("display.example")
            if showing { WaveformAppearanceExample() }
        }
    }

    private func colourPicker(_ title: String, selection: Binding<WaveColour>) -> some View {
        Picker(title, selection: selection) {
            ForEach(WaveColour.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }
}
