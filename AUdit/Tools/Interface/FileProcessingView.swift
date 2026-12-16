import SwiftUI
import UniformTypeIdentifiers

private struct QueuedAudio: Identifiable {
    var id = UUID()
    let url: URL
    var folder: URL?
}

struct FileProcessingView: View {
    let merge: Bool
    let disc: Bool
    let profile: AudioClipboard.Reference?
    let job: ToolWork
    @State private var files: [QueuedAudio] = []
    @State private var selected: UUID?
    @State private var steps: [BatchStep] = []
    @State private var selectedStep: UUID?
    @State private var editingStep: BatchStep?
    @State private var settings = EncoderSettings.defaults(for: .wave)
    @State private var addCues = true
    @State private var trimInputs: [CompressedEdit.Source] = []
    @State private var trimming = false
    @State private var mounted: [URL] = []
    @State private var recursive = true
    @State private var selectedDisc: URL?
    @State private var discChecked = false

    init(merge: Bool, disc: Bool, profile: AudioClipboard.Reference?, job: ToolWork, initialFiles: [URL] = []) {
        self.merge = merge
        self.disc = disc
        self.profile = profile
        self.job = job
        _files = State(initialValue: initialFiles.map { QueuedAudio(url: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if disc {
                HStack {
                    if mounted.isEmpty {
                        Text(discChecked ? "No audio CD is mounted." : "Checking for audio CDs…")
                    } else {
                        Picker("Audio CD", selection: $selectedDisc) {
                            ForEach(mounted, id: \.self) { Text($0.lastPathComponent).tag(Optional($0)) }
                        }
                    }
                    Spacer()
                    Button("Refresh") { Task { await refreshDiscs() } }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(disc ? "Tracks" : "Input files").font(.headline)
                List(files, selection: $selected) { file in
                    Text(file.url.lastPathComponent).helpTag(file.url.path).accessibilityValue(file.url.path).tag(file.id)
                }
                .frame(minHeight: 80, maxHeight: .infinity)
                HStack {
                    Button(disc ? "Add CD Tracks…" : "Add Files…", systemImage: "plus") {
                        ToolPanels.audioFiles(multiple: true, directory: selectedDisc) { urls in
                            add(urls, folder: nil)
                        }
                    }.disabled(disc && selectedDisc == nil)
                    if !disc && !merge {
                        Button("Add Folder…") { chooseInputs() }
                    }
                    Button("Remove", systemImage: "minus") { files.removeAll { $0.id == selected } }.disabled(selected == nil)
                    // Input order affects both joined passage order and the format inferred from
                    // the first file.
                    if merge { reorder(files: true) }
                }
                if !disc && !merge { Toggle("Include subfolders", isOn: $recursive) }
                if merge { Text("The first file sets the output sample rate and channel count.").font(.caption).foregroundStyle(.secondary) }
            }.disabled(job.running)
            if !merge {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Processing steps").font(.headline)
                    if !steps.isEmpty {
                        List(steps, selection: $selectedStep) { step in Text(step.effect.title).tag(step.id) }
                            .frame(minHeight: 60, maxHeight: 100)
                    }
                    HStack {
                        Menu("Add Step") {
                            Button("Effect…") { editingStep = BatchStep(effect: .waveform(.gain)) }
                            Button("Edit…") { editingStep = BatchStep(effect: .edit(.trim)) }
                            Button("Condition…") { editingStep = BatchStep(effect: .logic(.skipShort)) }
                        }
                        if let index = steps.firstIndex(where: { $0.id == selectedStep }) {
                            Button("Edit…") { editingStep = steps[index] }
                            Button("Remove") { steps.remove(at: index); selectedStep = nil }
                            reorder(files: false)
                        }
                    }
                    ExportEncodingPicker(settings: $settings)
                    HStack {
                        Button("Load Recipe…") { loadRecipe() }
                        Button("Save Recipe…") { saveRecipe() }
                    }
                }.disabled(job.running)
            } else {
                Toggle("Add a marker at the start of each file", isOn: $addCues).disabled(job.running)
            }
            ToolResults(job: job)
            HStack {
                Spacer()
                if merge {
                    Button("Trim and Join…") {
                        let inputs = files.map(\.url)
                        job.run(count: 1) { work in
                            work.activity = "Reading packet timing"
                            let sources = try await CompressedEdit.inspect(inputs)
                            try Task.checkCancellation()
                            trimInputs = sources
                            trimming = true
                        }
                    }.disabled(job.running || files.isEmpty)
                }
                Button(merge ? "Save Merged File…" : "Process to Folder…") {
                    if merge { chooseMergedFile() } else { chooseBatchFolder() }
                }.keyboardShortcut(.defaultAction).disabled(job.running || files.count < (merge ? 2 : 1))
            }
        }
        .padding(16).frame(minWidth: 420, minHeight: 340)
        .background(Color(nsColor: .windowBackgroundColor))
        .task { if disc { await refreshDiscs() } }
        .sheet(isPresented: $trimming) {
            CompressedEditView(entries: trimInputs.map(CompressedEditView.Entry.init), mark: addCues, job: job)
                .shortcutScope(CompressedEditView.scope).interactiveDismissDisabled(job.running)
        }
        .sheet(item: $editingStep) { step in
            BatchStepView(step: step) { result in
                if let index = steps.firstIndex(where: { $0.id == result.id }) { steps[index] = result }
                else { steps.append(result) }
                selectedStep = result.id
                editingStep = nil
            }.shortcutScope("Batch Step")
        }
    }

    @ViewBuilder private func reorder(files isFile: Bool) -> some View {
        let index = isFile ? files.firstIndex { $0.id == selected } : steps.firstIndex { $0.id == selectedStep }
        ForEach([-1, 1], id: \.self) { direction in
            Button(direction < 0 ? "Move Up" : "Move Down", systemImage: direction < 0 ? "arrow.up" : "arrow.down") {
                if let index {
                    if isFile { files.swapAt(index, index + direction) } else { steps.swapAt(index, index + direction) }
                }
            }.labelStyle(.iconOnly).disabled(index.map { !(0..<(isFile ? files.count : steps.count)).contains($0 + direction) } ?? true)
        }
    }

    private func refreshDiscs() async {
        mounted = (try? await MountedAudioDisc.volumes()) ?? []
        selectedDisc = mounted.first
        discChecked = true
    }

    private func add(_ urls: [URL], folder: URL?) {
        var known = Set(files.map { $0.url.standardizedFileURL })
        for url in urls where known.insert(url.standardizedFileURL).inserted {
            files.append(.init(url: url, folder: folder))
        }
    }

    private func chooseInputs() {
        let recursive = recursive
        ToolPanels.folder { folder in
            job.run(count: 1) { work in
                work.activity = "Finding audio files"
                let inputs = try await BatchInputs.files(in: folder, recursive: recursive)
                try Task.checkCancellation()
                add(inputs, folder: folder)
                if inputs.isEmpty { work.outputs.append(.init(text: "No audio files were found in this folder.")) }
            }
        }
    }

    private func loadRecipe() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            job.run(count: 1) { _ in
                let (format, actions, options) = try await BatchRecipe.read(url)
                try Task.checkCancellation()
                steps = actions
                selectedStep = nil
                settings = options ?? .defaults(for: format)
            }
        }
    }

    private func saveRecipe() {
        let recipe = BatchRecipe(encoding: settings.encoding, steps: steps, settings: settings)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Batch Recipe.json"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            job.run(count: 1) { _ in try await recipe.write(url) }
        }
    }

    private func chooseBatchFolder() {
        let inputs = files, effects = steps, options = settings
        ToolPanels.folder { folder in
            job.run(count: inputs.count) { job in
                try BatchRecipe.validateOrder(effects)
                if effects.contains(where: { $0.effect.definition?.requiresClipboard($0.values) == true }) {
                    await profile?.preparation?.value
                }
                let clipboard = profile?.audio
                for item in inputs {
                    let input = item.url
                    let scoped = item.folder?.startAccessingSecurityScopedResource() == true
                    defer { if scoped { item.folder?.stopAccessingSecurityScopedResource() } }
                    try Task.checkCancellation()
                    job.activity = input.lastPathComponent
                    do {
                        let url = try await SoundFileTools.batch(input: input, folder: folder, encoding: options.encoding,
                                                                 steps: effects, clipboard: clipboard, settings: options)
                        job.outputs.append(.init(text: url.lastPathComponent, file: url))
                    } catch is CancellationError { throw CancellationError() }
                    catch { job.outputs.append(.init(text: input.lastPathComponent + " — " + error.localizedDescription)) }
                    job.completed += 1
                }
            }
        }
    }

    private func chooseMergedFile() {
        let inputs = files.map(\.url), cues = addCues
        ExportAudioPanel.choose(name: "Merged Audio") { output, options in
            job.run(count: 1) { job in
                job.activity = "Merging audio"
                try await SoundFileTools.merge(inputs, to: output, encoding: options.encoding, addCues: cues, settings: options)
                job.outputs.append(.init(text: output.lastPathComponent, file: output))
            }
        }
    }
}

private struct BatchStepView: View {
    @Environment(\.dismiss) private var dismiss
    @State var step: BatchStep
    let commit: (BatchStep) -> Void

    private var choices: [BatchEffect] {
        switch step.effect {
        case .waveform, .catalog: BatchEffect.choices.filter { $0.definition != nil }
        case .edit: BatchEdit.allCases.map(BatchEffect.edit)
        case .logic: BatchLogic.allCases.map(BatchEffect.logic)
        }
    }

    var body: some View {
        VStack {
            Form {
                Picker("Operation", selection: $step.effect) {
                    ForEach(choices) { Text($0.title).tag($0) }
                }.onChange(of: step.effect) { _, _ in step.values = [:] }
                ForEach(step.effect.definition?.visibleParameters(for: 2, values: step.values) ?? step.effect.parameters) { parameter in
                    let binding = Binding(get: { step.values[parameter.id] ?? parameter.initial },
                                          set: { newValue in
                        if let definition = step.effect.definition { definition.assignParameter(parameter, value: newValue, to: &step.values) }
                        else { step.values[parameter.id] = newValue }
                    })
                    if parameter.hasFixedChoices { DiscreteEffectControl(parameter: parameter, value: binding) } else {
                    TextField(parameter.label, value: binding, format: .number).accessibilityIdentifier("batch.parameter." + parameter.id)
                    Text("\(parameter.range.lowerBound.formatted()) to \(parameter.range.upperBound.formatted())")
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let shape = step.effect.definition?.envelope(for: step.values) { EffectCurveEditor(kind: shape, values: $step.values) }
                if step.effect.definition?.requiresClipboard(step.values) == true { Text("Uses the audio copied before Batch Processing opened.").font(.caption) }
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { commit(step) }.keyboardShortcut(.defaultAction)
                    .disabled((try? step.validate()) == nil)
            }.padding(12)
        }.frame(minWidth: 360, minHeight: 240)
    }
}
