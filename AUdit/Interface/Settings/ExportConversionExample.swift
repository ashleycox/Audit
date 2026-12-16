import AudioToolbox
import SwiftUI

/// The same name expansion and normalised coefficients used by the
/// writer. This example needs no document, output folder or audio device.
struct ExportConversionExample: View {
    let settings: EncoderSettings
    let pattern: String

    var filename: String {
        do {
            let clip = try AudioClip.silence(frames: 1, sampleRate: 48_000, channels: 6)
            let plan = try ExportPlan(source: .waveform(clip, 0..<0, []), scope: .sound,
                                      documentName: "audit-demo", pattern: pattern, settings: [settings])
            return plan.files.first?.relativePath ?? ""
        } catch { return error.localizedDescription }
    }

    private var mapping: [String] {
        let labels: [AudioChannelLabel] = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center,
                                           kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]
        guard let matrix = try? StereoDownmix(channels: labels.count, labels: labels) else { return [] }
        let names = ["Left", "Right", "Centre", "LFE", "Left surround", "Right surround"]
        func percentage(_ value: Double) -> String {
            value.formatted(.percent.precision(.fractionLength(1)))
        }
        return matrix.weights.enumerated().map { index, weights in
            let (left, right) = weights
            if left == 0, right == 0 { return names[index] + " omitted" }
            if settings.channels == 1 { return names[index] + " at " + percentage((left + right) / 2) }
            var outputs = [String]()
            if left > 0 { outputs.append("left " + percentage(left)) }
            if right > 0 { outputs.append("right " + percentage(right)) }
            return names[index] + " to " + outputs.joined(separator: ", ")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(filename).fontWeight(.medium).textSelection(.enabled)
            if settings.channels == 0 {
                Text(settings.encoding == .mp3
                     ? "A 5.1 input needs mono or stereo for MP3."
                     : "A 5.1 input keeps all six channels.")
            } else {
                Text(settings.channels == 1 ? "5.1 to mono" : "5.1 to stereo")
                ForEach(mapping, id: \.self) { Text($0).monospacedDigit() }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
