import SwiftUI

private struct ExpressionSource: Identifiable {
    let id: Int
    let name: String
    weak var editor: EditorSession?
}

struct ExpressionPreset: Identifiable {
    let name: String
    let formula: String
    let factory: Bool
    var id: String { (factory ? "factory." : "saved.") + name }

    static let builtIn = [
        Self(name: "Sine Tone", formula: "y*sin(2*pi*f*t)", factory: true),
        Self(name: "White Noise", formula: "y-rand(2*y)", factory: true),
        Self(name: "Half Volume", formula: "wave(n)*0.5", factory: true)
    ]

    static func saved(in defaults: UserDefaults) -> [Self] {
        guard let data = defaults.data(forKey: "expressionPresets"),
              let formulas = try? JSONDecoder().decode([String: String].self, from: data) else { return [] }
        return formulas.map { Self(name: $0.key, formula: $0.value, factory: false) }
    }
}

struct ExpressionToolView: View {
    let job: ToolWork
    private let sources: [ExpressionSource]
    @State private var destination: Int
    @State private var formula = "y*sin(2*pi*f*t)"
    @State private var constants = AudioExpression.Constants()
    @State private var drafts = ProcessingDrafts()
    @State private var removing: String?
    @State private var replacing: String?
    @State private var seconds = 1.0
    @State private var sampleRate = 44_100.0
    @State private var channels = 1
    @State private var presetName = ""
    @AppStorage("expressionPresets") private var presetData = Data()
    @State private var transport = AudioTransport()
    @State private var previewID: UUID?

    init(editor: EditorSession?, job: ToolWork, preset: ExpressionPreset? = nil) {
        if let preset {
            _formula = State(initialValue: preset.formula)
            _presetName = State(initialValue: preset.factory ? "" : preset.name)
        }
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
    private var name: String { presetName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var formulaIssue: String? {
        do {
            let expression = try AudioExpression(formula)
            for id in expression.sourceIDs.sorted() where id != 0 && id != destination {
                if !sources.contains(where: { $0.id == id && $0.editor != nil }) {
                    return "Wave source \(id) is unavailable."
                }
            }
            return nil
        } catch { return error.localizedDescription }
    }

    private var durationIssue: String? {
        guard destination == 0, drafts[nil, "expression.rate"] == nil else { return nil }
        if (seconds * sampleRate).rounded() < 1 { return "Enter a duration of at least one sample frame." }
        return nil
    }

    private var valid: Bool {
        guard drafts.valid, formulaIssue == nil, durationIssue == nil else { return false }
        return destination == 0 || (editor?.selection.isEmpty == false && editor?.isBusy == false)
    }

    var body: some View {
        VStack {
            Form {
                Section { presetControls }
                Section {
                    Picker("Destination", selection: $destination) {
                        Text("New Sound").tag(0)
                        ForEach(sources) { source in Text(source.name).tag(source.id) }
                    }
                    if destination == 0 {
                        ProcessingValue(parameter: .init("expression.seconds", "Duration (seconds)", 0...86_400, 1),
                                        value: $seconds, drafts: drafts, identifier: "Duration (seconds)", issue: durationIssue)
                        ProcessingValue(parameter: .init("expression.rate", "Sample rate (Hz)", 1...384_000, 44_100),
                                        value: $sampleRate, drafts: drafts, identifier: "Sample rate (Hz)")
                        HStack {
                            Stepper("Channels: \(channels)", value: $channels, in: 1...32).accessibilityIdentifier("expression.channels")
                            ParameterReset(label: "Channels", id: "expression.channels", changed: channels != 1) { channels = 1 }
                        }
                    } else if editor == nil {
                        EffectDependencyWarning(text: "The destination has closed. Choose another sound.")
                    } else if editor?.selection.isEmpty == true {
                        EffectDependencyWarning(text: "Select some audio in the destination.")
                    }
                }
                Section("Expression") {
                    TextField("Formula", text: $formula, axis: .vertical).font(.body.monospaced())
                        .accessibilityLabel("Formula").shortcutField("Formula")
                    if let formulaIssue { EffectDependencyWarning(text: formulaIssue).font(.callout) }
                    Menu("Insert Source") {
                        ForEach(sources) { source in
                            Button("wave\(source.id) · " + source.name) { formula += "wave\(source.id)(n)" }
                                .disabled(source.editor == nil)
                        }
                    }.accessibilityIdentifier("Insert Source").disabled(sources.isEmpty)
                    constant("Constant x", id: "x", value: $constants.x, initial: 0)
                    constant("Constant y", id: "y", value: $constants.y, initial: 0.25)
                    constant("Frequency f", id: "f", value: $constants.f, initial: 440)
                }
            }.formStyle(.grouped).disabled(job.running)
            ToolResults(job: job)
            HStack {
                if previewID == nil {
                    Button("Preview") { evaluate(preview: true) }.disabled(!valid || job.running)
                } else {
                    Button("Stop Preview") { stopPreview() }
                }
                Spacer()
                Button(destination == 0 ? "Create Sound" : "Apply to Selection") { evaluate(preview: false) }
                    .keyboardShortcut(.defaultAction).disabled(!valid || job.running)
            }.padding([.horizontal, .bottom], 16)
        }.frame(minWidth: 360, minHeight: 320)
            .onChange(of: destination) {
                // These fields cease to exist for a document destination.
                drafts[nil, "expression.seconds"] = nil
                drafts[nil, "expression.rate"] = nil
                stopPreview()
            }
            .onChange(of: formula) { stopPreview() }
            .onChange(of: [seconds, sampleRate, Double(channels), constants.x, constants.y, constants.f]) { stopPreview() }
            .onChange(of: drafts.valid) { if !drafts.valid { stopPreview() } }
            .onDisappear { stopPreview() }
            .task(id: previewID) {
                // Identify the audition this task started so completion from an older render cannot
                // stop the current preview.
                guard let id = previewID else { return }
                while !Task.isCancelled && transport.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
                if !Task.isCancelled && previewID == id { stopPreview() }
            }
    }

    private func constant(_ label: String, id: String, value: Binding<Double>, initial: Double) -> some View {
        let limit = Double.greatestFiniteMagnitude
        let parameter = EffectParameter("expression." + id, id == "f" ? label + " (Hz)" : label, -limit...limit, initial)
        return ProcessingValue(parameter: parameter, value: value, drafts: drafts, identifier: label)
    }

    @ViewBuilder private var presetControls: some View {
        HStack {
            Menu("Load Preset") {
                ForEach(ExpressionPreset.builtIn) { preset in
                    Button(preset.name) { formula = preset.formula; presetName = "" }
                }
                if !presets.isEmpty { Divider() }
                ForEach(presets.keys.sorted(), id: \.self) { name in
                    Button(name) { if let saved = presets[name] { formula = saved; presetName = name } }
                }
            }.fixedSize().accessibilityIdentifier("Load Preset")
            TextField("Preset name", text: $presetName, prompt: Text("Preset name"))
                .labelsHidden().textFieldStyle(.roundedBorder).shortcutField("Preset name")
        }
        HStack {
            Spacer()
            Button("Save Preset") {
                if presets[name] != nil { replacing = name }
                else { changePreset(name, remove: false) }
            }.disabled(name.isEmpty || (try? AudioExpression(formula)) == nil || presets[name] == formula)
            .confirmationDialog("Replace the preset “\(name)”?", isPresented: Binding(
                get: { replacing != nil }, set: { if !$0 { replacing = nil } }
            ), titleVisibility: .visible, presenting: replacing) { item in
                Button("Replace Preset", role: .destructive) { changePreset(item, remove: false) }
                Button("Cancel", role: .cancel) {}
            }
            Button("Delete Preset") { removing = name }.disabled(presets[name] == nil)
                .confirmationDialog("Delete the preset “\(name)”?", isPresented: Binding(
                    get: { removing != nil }, set: { if !$0 { removing = nil } }
                ), titleVisibility: .visible, presenting: removing) { item in
                    Button("Delete Preset", role: .destructive) { changePreset(item, remove: true) }
                    Button("Cancel", role: .cancel) {}
                }
        }
    }

    private func changePreset(_ name: String, remove: Bool) {
        var saved = presets
        saved[name] = remove ? nil : formula
        if let data = try? JSONEncoder().encode(saved) {
            presetData = data
            presetName = remove ? "" : name
        }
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
