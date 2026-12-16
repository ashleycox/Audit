import SwiftUI

struct SpectrogramDisplaySettings: View {
    private var options = SpectrogramPreferences()

    var body: some View {
        Section("Spectrogram") {
            Picker("FFT size", selection: options.$fft) {
                Text("Automatic").tag(0)
                ForEach(SpectrogramOptions.sizes, id: \.self) { Text($0.formatted() + " points") }
            }.accessibilityIdentifier("spectrum.fft")
            Picker("Window", selection: options.$window) {
                ForEach(SpectrogramOptions.Window.allCases, id: \.self) { Text($0.rawValue) }
            }.accessibilityIdentifier("spectrum.window")
            Picker("Overlap", selection: options.$overlap) {
                Text("Automatic").tag(-1.0)
                ForEach(SpectrogramOptions.overlaps, id: \.self) { Text($0.formatted() + "%") }
            }.accessibilityIdentifier("spectrum.overlap")
            Picker("Frequency scale", selection: options.$logarithmic) {
                Text("Logarithmic").tag(true)
                Text("Linear").tag(false)
            }.accessibilityIdentifier("spectrum.logarithmic")
            field("Low frequency (Hz)", options.$low, key: "spectrum.low", limits: 0...384_000)
            field("High frequency (Hz)", options.$high, key: "spectrum.high", limits: 0...384_000)
            Text("Set High frequency to zero for half the sample rate. Logarithmic views start above zero.")
                .font(.callout).foregroundStyle(.secondary)
            field("Level floor (dBFS)", options.$floor, key: "spectrum.floor", limits: -160...0)
            field("Dynamic range (dB)", options.$range, key: "spectrum.range", limits: 1...180)
            Picker("Palette", selection: options.$palette) {
                ForEach(SpectrogramOptions.Palette.allCases, id: \.self) { Text($0.rawValue) }
            }.accessibilityIdentifier("spectrum.palette")
            Text("These settings affect the display and inspection readings. They leave spectral repair unchanged.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func field(_ title: String, _ value: Binding<Double>, key: String, limits: ClosedRange<Double>) -> some View {
        TextField(title, value: value, format: .number.grouping(.never))
            .accessibilityIdentifier(key)
            .onSubmit { value.wrappedValue = max(limits.lowerBound, min(limits.upperBound, value.wrappedValue)) }
    }
}
