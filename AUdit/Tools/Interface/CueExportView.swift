import SwiftUI

struct CueExportView: View {
    let clip: AudioClip
    let cues: [Int]
    let name: String
    let job: ToolWork
    @State private var settings = EncoderSettings.defaults(for: .wave)
    var intervals: [Range<Int>] { SoundFileTools.sections(frames: clip.frameCount, cues: cues) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline)
            List(Array(intervals.enumerated()), id: \.offset) { index, range in
                HStack {
                    Text("Section \(index + 1)")
                    Spacer()
                    Text("\(EditorTime.string(frame: range.lowerBound, rate: clip.sampleRate)) – \(EditorTime.string(frame: range.upperBound, rate: clip.sampleRate))")
                        .monospacedDigit()
                }
            }
            ExportEncodingPicker(settings: $settings).disabled(job.running)
            ToolResults(job: job)
            HStack {
                Spacer()
                Button("Export Sections to Folder…") {
                    // Freeze the section list and encoder choices before opening the folder picker.
                    // The same settings apply to every output in this run.
                    let ranges = intervals, options = settings
                    ToolPanels.folder { folder in
                        job.run(count: ranges.count) { progress in
                            for (index, interval) in ranges.enumerated() {
                                try Task.checkCancellation()
                                progress.activity = "Section \(index + 1)"
                                let url = try await SoundFileTools.split(clip, interval: interval, number: index + 1,
                                                                         name: name, folder: folder, encoding: options.encoding, settings: options)
                                progress.outputs.append(.init(text: url.lastPathComponent, file: url))
                                progress.completed += 1
                            }
                        }
                    }
                }.keyboardShortcut(.defaultAction).disabled(job.running || intervals.count < 2)
            }
        }.padding(16).frame(minWidth: 380, minHeight: 280)
    }
}
