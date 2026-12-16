import SwiftUI

/// The displayed bin width can differ from the processing grid. Report
/// both, especially at the top edge where the Nyquist bin has no partner.
struct SpectralLimits {
    let selection: SpectralSelection
    let rate: Double
    let channel: Int
    let options: SpectrogramOptions

    func bins(size: Int) -> ClosedRange<Int> {
        func index(_ frequency: Double) -> Int {
            min(size / 2, max(0, Int((frequency / rate * Double(size)).rounded())))
        }
        return index(selection.frequencies.lowerBound)...index(selection.frequencies.upperBound)
    }

    private var repairSize: Int { SpectralRepair.size(for: rate) }

    var description: String {
        let displayed = bins(size: options.size(rate: rate))
        let processed = bins(size: repairSize)
        let start = EditorTime.string(frame: selection.frames.lowerBound, rate: rate)
        let end = EditorTime.string(frame: selection.frames.upperBound, rate: rate)
        let resolution = (rate / Double(repairSize)).formatted(.number.precision(.fractionLength(0...3)))
        return "Channel \(channel + 1) · \(start) – \(end)\nDisplay bins \(displayed.lowerBound)–\(displayed.upperBound) · Repair bins \(processed.lowerBound)–\(processed.upperBound) (\(resolution) Hz each)"
    }

    var warning: String? {
        let width = selection.frequencies.upperBound - selection.frequencies.lowerBound
        let axis = SpectrogramFrequencyAxis(rate: rate, options: options)
        var notes = [String]()
        if selection.frames.count < 3 { notes.append("Select at least three frames to apply a repair.") }
        else if selection.frames.count < repairSize { notes.append("The repair window extends beyond the selection. Only selected frames change.") }
        if width < rate / Double(repairSize) { notes.append("The band is narrower than one repair bin. Nearby frequencies may change.") }
        if !axis.contains(selection.frequencies.lowerBound) || !axis.contains(selection.frequencies.upperBound) {
            notes.append("Part of this band lies outside the displayed frequencies.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }
}

struct SpectralLimitsView: View {
    let limits: SpectralLimits

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(limits.description).monospacedDigit()
            if let warning = limits.warning {
                Label(warning, systemImage: "exclamationmark.triangle")
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}

/// Edge grips represent the actual limits. A clipped or off-screen edge
/// cannot be dragged accidentally while selecting a different passage.
enum SpectralEdge {
    case start, finish, low, high

    static func nearest(to point: CGPoint, selection: SpectralSelection, scale: WaveformTimeScale,
                        axis: SpectrogramFrequencyAxis, height: CGFloat) -> Self? {
        let left = scale.x(at: selection.frames.lowerBound)
        let right = scale.x(at: selection.frames.upperBound)
        let top = axis.fraction(at: selection.frequencies.upperBound) * height
        let bottom = axis.fraction(at: selection.frequencies.lowerBound) * height
        guard point.x >= left - 5, point.x <= right + 5, point.y >= top - 5, point.y <= bottom + 5 else { return nil }
        var options: [(Self, CGFloat)] = []
        if left >= 0 { options.append((.start, abs(point.x - left))) }
        if right <= scale.width { options.append((.finish, abs(point.x - right))) }
        if axis.contains(selection.frequencies.lowerBound) { options.append((.low, abs(point.y - bottom))) }
        if axis.contains(selection.frequencies.upperBound) { options.append((.high, abs(point.y - top))) }
        return options.filter { $0.1 <= 5 }.min { $0.1 < $1.1 }?.0
    }

    func moving(_ value: SpectralSelection, frame: Int, frequency: Double) -> SpectrogramDrag {
        let time = value.frames, band = value.frequencies
        switch self {
        case .start: return .init(frames: min(frame, time.upperBound - 1)..<time.upperBound, frequencies: band)
        case .finish: return .init(frames: time.lowerBound..<max(time.lowerBound + 1, frame), frequencies: band)
        case .low: return .init(frames: time, frequencies: min(frequency, band.upperBound.nextDown)...band.upperBound)
        case .high: return .init(frames: time, frequencies: band.lowerBound...max(band.lowerBound.nextUp, frequency))
        }
    }
}
