import SwiftUI

@MainActor @Observable final class RackEditor {
    private let editor: EditorSession?
    private let target: ClipEditTarget?
    private let revision: UInt64?
    let audio: AudioClip
    let defaults: UserDefaults
    let bounds: Range<Int>
    let selection: Range<Int>
    let preview: EditPreviewPlayer
    var plan: RackPlan
    var selected: UUID?
    var channels: Set<Int>
    var match = true
    var task: Task<Void, Never>?
    var message = ""
    var index: Int? { plan.steps.firstIndex { $0.id == selected } }

    init(audio: AudioClip, defaults: UserDefaults, editor: EditorSession? = nil, target: ClipEditTarget? = nil) {
        self.editor = editor
        self.target = target
        self.defaults = defaults
        self.audio = audio
        revision = editor?.waveformRevision
        preview = EditPreviewPlayer(defaults: defaults)
        let extent = target?.region.source ?? 0..<audio.frameCount
        bounds = extent
        if let target {
            let region = target.region
            let intersection = target.session.selection.clamped(to: region.start..<region.end)
            let start = intersection.lowerBound - region.start + region.source.lowerBound
            selection = intersection.isEmpty ? extent : start..<(start + intersection.count)
        } else {
            selection = editor.flatMap { $0.selection.isEmpty ? nil : $0.selection } ?? extent
        }
        channels = Set(editor?.selectedChannels ?? Array(0..<audio.channelCount))
        plan = audio.rack?.plan ?? RackPlan()
        selected = plan.steps.first?.id
    }

    func show() {
        AudioEditSheet.show("Effects Rack", size: .init(width: 800, height: 510), defaults: defaults) {
            EffectsRackView(model: self, dismiss: $0)
        }
    }

    func add(_ processor: RackStep.Processor) {
        let step = RackStep(processor: processor, ranges: [selection], channels: channels.sorted())
        plan.steps.append(step)
        selected = step.id
    }

    func plugins(edit: Bool) {
        let old = edit ? index : nil
        let step = old.map { plan.steps[$0] }
        var original = [PluginInsert]()
        if case .plugin(let insert) = step?.processor { original = [insert] }
        PluginWindows.shared.edit(original, title: "Rack Plug-ins", channelInserts: (step?.channels.count ?? channels.count) == 2, defaults: defaults) { [weak self] chain in
            guard let self, !plan.frozen, task == nil, !chain.isEmpty else { return }
            var start = plan.steps.count
            if let step {
                guard let i = plan.steps.firstIndex(where: { $0.id == step.id }) else { return }
                start = i
                plan.steps.remove(at: i)
            }
            let additions = chain.map { insert -> RackStep in
                var plugin = insert
                plugin.bypassed = false
                return RackStep(processor: .plugin(plugin), ranges: step?.ranges ?? [selection],
                                channels: step?.channels ?? channels.sorted(), bypassed: insert.bypassed || step?.bypassed == true)
            }
            plan.steps.insert(contentsOf: additions, at: start)
            selected = additions.first?.id
        }
    }

    func perform(original: Bool = false, apply: Bool = false, dismiss: @escaping () -> Void) {
        guard task == nil else { return }
        preview.stop()
        message = ""
        let changes = plan
        task = WorkingFolders.task(in: defaults) { [self] in
            defer { task = nil }
            do {
                let dry = (audio.rack?.dry ?? audio).sliced(selection)
                if !apply && original && !match { preview.play(dry); return }
                let rendered = try await changes.render(audio)
                try Task.checkCancellation()
                if !apply {
                    let wet = rendered.sliced(selection)
                    let sample = match ? try await RackPlan.matched(dry, wet, original: original) : wet
                    try Task.checkCancellation()
                    preview.play(sample)
                    return
                }
                if let editor {
                    guard editor.waveformRevision == revision, !editor.isBusy else { throw AudioEditError.invalidRange }
                    editor.change(to: rendered, playhead: editor.position, selected: editor.selection, name: "Edit Effects Rack")
                } else if let target {
                    // A shared source may be used by another region or take.
                    // Fork just this reference, retaining both trim handles.
                    var project = target.session.project
                    guard target.session.editingAvailable, target.revision == target.session.revision,
                          let t = project.tracks.firstIndex(where: { $0.id == target.track && !$0.locked }),
                          let r = project.tracks[t].regions.firstIndex(where: { $0.id == target.region.id }) else {
                        throw AudioEditError.invalidRange
                    }
                    let id = UUID()
                    project.assets[id] = rendered
                    project.tracks[t].regions[r].asset = id
                    guard target.session.commit(project, action: "Edit Clip Effects Rack") else { throw AudioEditError.invalidRange }
                }
                dismiss()
            } catch is CancellationError {} catch { message = error.localizedDescription }
        }
    }
}

struct EffectsRackView: View {
    @Bindable var model: RackEditor
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Effects Rack").font(.title2.bold())
                    Spacer()
                    Toggle("Bypass rack", isOn: $model.plan.bypassed).disabled(model.plan.frozen)
                    Toggle("Freeze", isOn: $model.plan.frozen).disabled(model.plan.steps.isEmpty)
                }
                HStack {
                    Menu("Add Effect") {
                        ForEach(EffectDefinition.all.filter { !$0.changesFormat && $0.supports(channels: model.channels.count) }, id: \.title) { effect in
                            Button(effect.title) {
                                let values = EffectPreferences.initial(effect, channels: model.channels.count, defaults: model.defaults)
                                model.add(.effect(.init(title: effect.title, values: values)))
                            }
                        }
                    }.fixedSize()
                    Button("Add Plug-ins…") { model.plugins(edit: false) }
                    Spacer()
                    Text("Selection · \(model.selection.count) frames").foregroundStyle(.secondary)
                    Menu("Channels (\(model.channels.count))") {
                        Button("All") { model.channels = Set(0..<model.audio.channelCount) }
                        ForEach(0..<model.audio.channelCount, id: \.self) { channel in
                            Toggle("Channel \(channel + 1)", isOn: Binding(get: { model.channels.contains(channel) }, set: { enabled in
                                if enabled { model.channels.insert(channel) }
                                else if model.channels.count > 1 { model.channels.remove(channel) }
                            }))
                        }
                    }.fixedSize().accessibilityIdentifier("Channels")
                }.disabled(model.plan.frozen)
                HSplitView {
                    List(selection: $model.selected) {
                        ForEach(model.plan.steps) { step in
                            Label(step.title, systemImage: step.bypassed ? "circle" : "checkmark.circle")
                                .accessibilityValue(step.bypassed ? "Bypassed" : "Active").tag(step.id)
                        }
                    }.frame(minWidth: 200, idealWidth: 265)
                    ScrollView {
                        if let index = model.index {
                            parameters(model.plan.steps[index]).id(model.plan.steps[index].id)
                                .disabled(model.plan.frozen)
                        } else {
                            Text("Add an effect or a plug-in to the current selection. Each step keeps its own channels and frame range.")
                                .frame(maxWidth: .infinity, alignment: .leading).padding()
                        }
                    }.frame(minWidth: 385)
                }
                HStack {
                    Button("Move Up") { move(-1) }.disabled((model.index ?? 0) == 0)
                    Button("Move Down") { move(1) }.disabled((model.index ?? model.plan.steps.count) >= model.plan.steps.count - 1)
                    Button("Remove") {
                        if let i = model.index { model.plan.steps.remove(at: i); model.selected = model.plan.steps.first?.id }
                    }.disabled(model.index == nil)
                    Spacer()
                    if model.plan.frozen { Text("Uncheck Freeze to edit the rack.").foregroundStyle(.secondary) }
                }.disabled(model.plan.frozen)
                Divider()
                HStack {
                    Button("Play Original") { model.perform(original: true, dismiss: dismiss) }
                    Button("Play Rack") { model.perform(dismiss: dismiss) }
                    Button("Stop") { model.preview.stop() }
                    Toggle("Match loudness", isOn: $model.match)
                }
            }.disabled(model.task != nil)
            HStack {
                if model.task != nil { ProgressView().controlSize(.small) }
                Text(model.preview.issue ?? model.message).foregroundStyle(.red).lineLimit(3)
                Spacer()
                Button("Cancel") { model.task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { model.perform(apply: true, dismiss: dismiss) }
                    .disabled(model.task != nil || model.plan == (model.audio.rack?.plan ?? RackPlan()))
            }
        }.padding(18).onDisappear { model.task?.cancel(); model.preview.stop() }
    }

    private func move(_ offset: Int) {
        guard let i = model.index, model.plan.steps.indices.contains(i + offset) else { return }
        model.plan.steps.swapAt(i, i + offset)
    }

    private func modify(_ id: UUID, _ operation: (inout RackStep) -> Void) {
        if let index = model.plan.steps.firstIndex(where: { $0.id == id }) { operation(&model.plan.steps[index]) }
    }

    private func parameters(_ step: RackStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(step.title).font(.headline)
            Toggle("Bypass step", isOn: Binding(get: { step.bypassed }, set: { value in modify(step.id) { $0.bypassed = value } }))
            Text("Channels " + step.channels.map { String($0 + 1) }.joined(separator: ", "))
            Text(step.ranges.map { "Frames \($0.lowerBound) to \($0.upperBound - 1)" }.joined(separator: ", "))
            HStack {
                Button("Use Selection") {
                    modify(step.id) { $0.ranges = [model.selection]; $0.channels = model.channels.sorted() }
                }
                Button("Use Entire Clip") {
                    modify(step.id) { $0.ranges = [model.bounds]; $0.channels = model.channels.sorted() }
                }
            }
            Divider()
            switch step.processor {
            case .plugin(let insert):
                Text(insert.descriptor.formatName)
                Button("Edit Plug-in…") { model.plugins(edit: true) }
            case .effect(let settings):
                if let effect = EffectDefinition(title: settings.title) {
                    let values = Binding(get: { settings.values }, set: { next in
                        modify(step.id) { item in
                            var new = settings
                            new.values = next
                            item.processor = .effect(new)
                        }
                    })
                    if let kind = effect.envelope(for: settings.values) { EffectCurveEditor(kind: kind, values: values) }
                    ForEach(effect.visibleParameters(for: step.channels.count, values: settings.values)) { parameter in
                        let value = Binding(get: { values.wrappedValue[parameter.id] ?? parameter.initial },
                                            set: { effect.assignParameter(parameter, value: $0, to: &values.wrappedValue) })
                        if parameter.hasFixedChoices { DiscreteEffectControl(parameter: parameter, value: value) }
                        else {
                            LabeledContent(parameter.label) {
                                TextField(parameter.label, value: value, format: .number).frame(width: 108)
                                    .accessibilityIdentifier("rack.parameter." + parameter.id)
                            }
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
}
