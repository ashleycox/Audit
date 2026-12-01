import SwiftUI

private struct ExpressionSource: Identifiable {
    let id: Int
    let name: String
    weak var editor: EditorSession?
}

struct ExpressionToolView: View {
    let job: ToolWork
    private let sources: [ExpressionSource]
    @State private var destination: Int
    @State private var formula = "y*sin(2*pi*f*t)"
    @State private var constants = AudioExpression.Constants()
    @State private var seconds = 1.0
    @State private var sampleRate = 44_100.0
    @State private var channels = 1
    @State private var presetName = ""
    @AppStorage("expressionPresets") private var presetData = Data()
    @State private var transport = AudioTransport()
    @State private var previewID: UUID?

    init(editor: EditorSession?, job: ToolWork) {
        self.job = job
        let docs = NSDocumentController.shared.documents.compactMap { $0 as? SoundDocument }
        let sources = docs.enumerated().compactMap { i, doc in
            doc.session.map { ExpressionSource(id: i + 1, name: doc.displayName, editor: $0) }
        }
        self.sources = sources
        _destination = State(initialValue: sources.first { $0.editor === editor && editor?.selection.isEmpty == false }?.id ?? 0)
    }

    private var editor: EditorSession? { sources.first { $0.id == destination }?.editor }
    private var presets: [String: String] { (try? JSONDecoder().decode([String: String].self, from: presetData)) ?? [:] }
    private var valid: Bool {
        !formula.isEmpty && constants.x.isFinite && constants.y.isFinite && constants.f.isFinite &&
        (destination == 0 ? seconds.isFinite && seconds > 0 && seconds <= 86_400 && (1...384_000).contains(sampleRate) :
            editor?.selection.isEmpty == false && editor?.isBusy == false)
    }

    var body: some View {
        VStack {
            Form {
                Picker("Destination", selection: $destination) {
                    Text("New Sound").tag(0)
                    ForEach(sources) { source in Text(source.name).tag(source.id) }
                }
                if destination == 0 {
                    TextField("Duration (seconds)", value: $seconds, format: .number)
                    TextField("Sample rate (Hz)", value: $sampleRate, format: .number)
                    Stepper("Channels: \(channels)", value: $channels, in: 1...32).accessibilityIdentifier("expression.channels")
                }
                Section("Expression") {
                    TextField("Formula", text: $formula, axis: .vertical).font(.body.monospaced())
                    HStack {
                        Menu("Insert Source") { ForEach(sources) { source in
                            Button("wave\(source.id) · " + source.name) { formula += "wave\(source.id)(n)" }
                        } }.disabled(sources.isEmpty)
                        Menu("Load Preset") {
                            Button("Sine Tone") { formula = "y*sin(2*pi*f*t)" }
                            Button("White Noise") { formula = "y-rand(2*y)" }
                            Button("Half Volume") { formula = "wave(n)*0.5" }
                            ForEach(presets.keys.sorted(), id: \.self) { name in Button(name) { if let saved = presets[name] { formula = saved } } }
                        }
                    }
                    LabeledContent("x") { TextField("Constant x", value: $constants.x, format: .number).labelsHidden() }
                    LabeledContent("y") { TextField("Constant y", value: $constants.y, format: .number).labelsHidden() }
                    TextField("Frequency f", value: $constants.f, format: .number)
                    TextField("Preset name", text: $presetName)
                    HStack {
                        Button("Save Preset") { changePreset(remove: false) }.disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || formula.isEmpty)
                        Button("Delete Preset") { changePreset(remove: true) }.disabled(presets[presetName.trimmingCharacters(in: .whitespacesAndNewlines)] == nil)
                    }
                }
            }.formStyle(.grouped).disabled(job.running)
            ToolResults(job: job)
            HStack {
                Button("Preview") { evaluate(preview: true) }.disabled(!valid || job.running)
                Button("Stop Preview") { stopPreview() }.disabled(previewID == nil)
                Spacer()
                Button(destination == 0 ? "Create Sound" : "Apply to Selection") { evaluate(preview: false) }
                    .keyboardShortcut(.defaultAction).disabled(!valid || job.running)
            }.padding([.horizontal, .bottom], 16)
        }.frame(minWidth: 360, minHeight: 320).onDisappear { stopPreview() }
            .task(id: previewID) {
                // Identify the audition this task started so completion from an older render cannot
                // stop the current preview.
                guard let id = previewID else { return }
                while !Task.isCancelled && transport.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
                if !Task.isCancelled && previewID == id { stopPreview() }
            }
    }

    private func changePreset(remove: Bool) {
        var saved = presets
        saved[presetName.trimmingCharacters(in: .whitespacesAndNewlines)] = remove ? nil : formula
        if let data = try? JSONEncoder().encode(saved) { presetData = data }
    }

    private func stopPreview() {
        transport.stop()
        previewID = nil
    }

    private func evaluate(preview: Bool) {
        stopPreview()
        let target = editor, destinationID = destination == 0 ? nil : destination
        guard valid, destination == 0 || NSDocumentController.shared.documents.contains(where: { ($0 as? SoundDocument)?.session === target }) else { return }
        let constants = constants, text = formula, duration = seconds, rate = sampleRate, channelCount = channels
        let inputs = Dictionary(uniqueKeysWithValues: sources.compactMap { item -> (Int, AudioClip)? in
            guard let model = item.editor else { return nil }
            return (item.id, model.clip.sliced(model.selection))
        })
        let time = target.map { Double($0.selection.lowerBound) / $0.clip.sampleRate } ?? 0
        job.run(count: 1) { work in
            let expression = try AudioExpression(text)
            work.activity = "Evaluating expression"
            if let target, !preview {
                target.halt()
                let revision = target.waveformRevision
                let change = try await ChannelEditing.render(target.clip, channels: Array(target.selectedChannels), range: target.selection) { clip in
                    try await expression.render(clip, constants: constants, timeOrigin: time, sources: inputs, destinationID: destinationID)
                }
                try Task.checkCancellation()
                guard revision == target.waveformRevision, !target.isBusy,
                      NSDocumentController.shared.documents.contains(where: { ($0 as? SoundDocument)?.session === target }) else {
                    throw ToolFailure.problem("The sound changed or closed during evaluation. Open it and evaluate again.")
                }
                target.change(to: change.output, playhead: change.selected.lowerBound, selected: change.selected, name: "Expression Evaluator")
                work.outputs.append(.init(text: "Applied to selection."))
                return
            }
            let clip: AudioClip
            if let target {
                target.halt()
                clip = try await ChannelEditing.selected(target.clip.sliced(target.selection), channels: Array(target.selectedChannels))
            } else {
                let frames = Int((rate * duration).rounded())
                guard frames > 0 else { throw ToolFailure.problem("The duration is shorter than one sample frame.") }
                clip = try .silence(frames: frames, sampleRate: rate, channels: channelCount)
            }
            let result = try await expression.render(clip, constants: constants, timeOrigin: time, sources: inputs,
                                                     destinationID: destinationID, maximumFrames: preview ? Int(clip.sampleRate * 5) : nil)
            try Task.checkCancellation()
            if preview {
                let audition = if let target { try await ChannelEditing.audition(result, channels: Array(target.selectedChannels), sourceCount: target.clip.channelCount) }
                               else { result }
                try Task.checkCancellation()
                try transport.start(audition, at: 0, rate: 1, until: audition.frameCount)
                previewID = UUID()
            }
            else { try ToolDocuments.open(result, name: "Expression") }
        }
    }

}
