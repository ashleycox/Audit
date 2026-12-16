import SwiftUI

@MainActor @Observable final class RackEditor {
    let editor: EditorSession?
    let target: ClipEditTarget?
    private let revision: UInt64?
    let audio: AudioClip
    let defaults: UserDefaults
    let bounds: Range<Int>
    let selection: Range<Int>
    let preview: RackPlayback
    @ObservationIgnored var cache: (plan: RackPlan, audio: AudioClip)?
    let drafts = ProcessingDrafts()
    var plan: RackPlan
    var selected: UUID?
    var channels: Set<Int>
    var insertEntire = false
    var listening: ComparisonOptions
    var task: Task<Void, Never>?
    var message = ""
    var index: Int? { plan.steps.firstIndex { $0.id == selected } }

    init(audio: AudioClip, defaults: UserDefaults, editor: EditorSession? = nil, target: ClipEditTarget? = nil, player: (any WaveformPlayback)? = nil) {
        self.editor = editor
        self.target = target
        self.defaults = defaults
        self.audio = audio
        revision = editor?.waveformRevision
        preview = RackPlayback(player: player ?? AudioTransport(defaults: defaults))
        listening = ComparisonOptions(defaults: defaults)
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

    func commit(flatten: Bool = false, dismiss: @escaping () -> Void) {
        guard task == nil, flatten ? renderable : canSave else { return }
        preview.stop()
        message = flatten ? "Rendering audio…" : "Preparing rack…"
        let changes = plan
        task = WorkingFolders.task(in: defaults) { [self] in
            defer { task = nil }
            do {
                var rendered = try await materialized(changes)
                try Task.checkCancellation()
                guard plan == changes else { throw AudioEditError.invalidRange }
                if flatten { rendered.rack = nil }
                let action = flatten ? "Render Rack to Audio" : "Edit Effects Rack"
                if let editor {
                    guard editor.waveformRevision == revision, !editor.isBusy else { throw AudioEditError.invalidRange }
                    editor.change(to: rendered, playhead: editor.position, selected: editor.selection, name: action)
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
                    guard target.session.commit(project, action: action) else { throw AudioEditError.invalidRange }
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
                    Text("Effects Rack").font(.headline)
                    Spacer()
                    Toggle("Bypass rack", isOn: $model.plan.bypassed).disabled(model.plan.frozen || model.plan.steps.isEmpty)
                    Toggle("Freeze", isOn: $model.plan.frozen).disabled(model.plan.steps.isEmpty || (!model.plan.frozen && (!model.drafts.valid || model.plan.bypassed)))
                }
                HStack {
                    Picker("Apply new steps to", selection: $model.insertEntire) {
                        Text("Selection").tag(false)
                        Text("Entire Clip").tag(true)
                    }
                    .fixedSize().disabled(model.selection == model.bounds)
                    .accessibilityIdentifier("Insertion range")
                    channelPicker("Channels", active: model.channels) { model.channels = $0 }
                    Spacer()
                    Menu("Add Effect") {
                        ForEach(EffectDefinition.all, id: \.title) { effect in
                            let step = model.candidate(effect)
                            let issue = ProjectEffectLibrary.issue(effect, in: model.defaults) ?? step.issue(rate: model.audio.sampleRate)
                            Button(issue.map { effect.title + " · " + $0 } ?? effect.title) {
                                model.add(step.processor)
                            }.disabled(issue != nil)
                        }
                    }.fixedSize().accessibilityIdentifier("Add Effect")
                    Button("Add Plug-ins…") { model.plugins(edit: false) }
                }.disabled(model.plan.frozen)
                HSplitView {
                    List(selection: $model.selected) {
                        ForEach(model.plan.steps) { step in
                            Label(step.title, systemImage: !model.drafts.valid(step.id) ? "exclamationmark.triangle" : step.bypassed ? "circle" : "checkmark.circle")
                                .accessibilityValue(!model.drafts.valid(step.id) ? "Check parameters" : step.bypassed ? "Bypassed" : "Active")
                                .tag(step.id)
                        }
                    }.frame(minWidth: 200, idealWidth: 265)
                        .accessibilityLabel("Rack steps").shortcutField("Rack steps")
                        // Native list navigation supplies Up and Down. Retain
                        // custom bindings without duplicate step buttons.
                        .shortcutAction(target("Previous Step"), enabled: (model.index ?? 0) > 0) { select(-1) }
                        .shortcutAction(target("Next Step"), enabled: (model.index ?? -1) + 1 < model.plan.steps.count) { select(1) }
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
                    Button("Move Up") { move(-1) }.disabled(model.plan.frozen || (model.index ?? 0) == 0)
                    Button("Move Down") { move(1) }.disabled(model.plan.frozen || (model.index ?? model.plan.steps.count) >= model.plan.steps.count - 1)
                    Button("Remove") { model.remove() }.disabled(model.plan.frozen || model.index == nil)
                    Spacer()
                    if model.plan.frozen { Text("Uncheck Freeze to edit the rack.").foregroundStyle(.secondary) }
                }
            }.disabled(model.task != nil)
            Divider()
            AuditionComparisonControls(scope: "Effects Rack", previewID: "rack.preview",
                                       mode: model.preview.original.map { $0 ? .original : .processed },
                                       options: $model.listening, detail: model.preview.status,
                                       available: model.active && model.settingsValid,
                                       originalAvailable: !model.selection.isEmpty,
                                       fixedLength: true, context: model.contextLabel, busy: model.task != nil,
                                       measurement: model.measurement,
                                       play: model.listen, stop: model.stop)
                .shortcutAction(target("Play Rack"), enabled: model.task == nil && model.active && model.settingsValid) {
                    model.listen(original: false)
                }
                .shortcutAction(target("Stop"), enabled: model.task != nil || model.preview.original != nil) { model.stop() }
            if !model.message.isEmpty {
                if model.task == nil { EffectDependencyWarning(text: model.message) }
                else { Text(model.message).font(.callout) }
            } else if model.plan.bypassed {
                Text("Rack bypassed. Saving keeps the settings and plays the original.").font(.callout)
            }
            ProcessingActions(cancel: { model.stop(); dismiss() }) {
                Button("Reset Step", action: resetStep)
                    .accessibilityIdentifier("processing.resetAll")
                    .disabled(model.task != nil || model.plan.frozen || !canReset)
                Button("Render to Audio") { model.commit(flatten: true, dismiss: dismiss) }
                    .disabled(model.task != nil || !model.renderable)
                    .helpTag("Replace the rack with its rendered audio.")
                if model.task != nil { ProgressView().controlSize(.small) }
            } primary: {
                Button(model.commitTitle) { model.commit(dismiss: dismiss) }
                    .accessibilityIdentifier("Apply")
                    .disabled(!model.canSave)
            }
        }.padding(18)
        .onChange(of: model.plan) { model.preview.stop() }
        .onChange(of: model.drafts.valid) { if !model.drafts.valid { model.preview.stop() } }
        .onChange(of: model.listening) {
            if let original = model.preview.original { model.listen(original: original) }
        }
        .onDisappear { model.stop() }
    }

    private func target(_ name: String) -> ShortcutTarget {
        .init(kind: "control", context: "Effects Rack", name: name, action: "Activate")
    }

    private var canReset: Bool {
        guard let index = model.index, case .effect(let settings) = model.plan.steps[index].processor,
              let effect = EffectDefinition(title: settings.title) else { return false }
        return !effect.parameters(for: model.plan.steps[index].channels.count).isEmpty
    }

    /// Only reset the parameters. The user's chosen range, channels, order
    /// and bypass state belong to the rack and survive preset changes.
    private func resetStep() {
        guard model.task == nil, !model.plan.frozen, let index = model.index,
              case .effect(var settings) = model.plan.steps[index].processor,
              let effect = EffectDefinition(title: settings.title) else { return }
        model.drafts.clear(model.plan.steps[index].id)
        settings.values = effect.defaults(channels: model.plan.steps[index].channels.count)
        model.plan.steps[index].processor = .effect(settings)
    }

    private func channelPicker(_ title: String, active: Set<Int>, change: @escaping (Set<Int>) -> Void) -> some View {
        let total = model.audio.channelCount
        let summary = active.count == total ? "All" : active.sorted().map { String($0 + 1) }.joined(separator: ", ")
        return Menu(title + " · " + summary) {
            Button("All") { change(Set(0..<total)) }
            ForEach(0..<total, id: \.self) { channel in
                Toggle("Channel \(channel + 1)", isOn: Binding(get: { active.contains(channel) }, set: { enabled in
                    var updated = active
                    if enabled { updated.insert(channel) } else { updated.remove(channel) }
                    change(updated)
                })).disabled(active.count == 1 && active.contains(channel))
            }
        }
        .frame(maxWidth: 185)
        .accessibilityIdentifier(title)
        .accessibilityValue(summary)
    }

    private func move(_ offset: Int) {
        guard let i = model.index, model.plan.steps.indices.contains(i + offset) else { return }
        model.plan.steps.swapAt(i, i + offset)
    }

    private func select(_ offset: Int) {
        let index = (model.index ?? -1) + offset
        guard model.task == nil, model.plan.steps.indices.contains(index) else { return }
        model.selected = model.plan.steps[index].id
    }

    private func modify(_ id: UUID, _ operation: (inout RackStep) -> Void) {
        if let index = model.plan.steps.firstIndex(where: { $0.id == id }) { operation(&model.plan.steps[index]) }
    }

    private func parameters(_ step: RackStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .effect(let settings) = step.processor, let effect = EffectDefinition(title: settings.title),
               !effect.parameters(for: step.channels.count).isEmpty {
                HStack {
                    StepPresets(effect: effect, defaults: model.defaults, channels: step.channels.count,
                                values: settings.values, valid: model.drafts.valid(step.id)) { replacement in
                        model.drafts.clear(step.id)
                        modify(step.id) { item in
                            var new = settings
                            new.values = replacement
                            item.processor = .effect(new)
                        }
                    }
                }
                .controlSize(.small)
            }
            HStack {
                Toggle("Bypass step", isOn: Binding(get: { step.bypassed }, set: { value in modify(step.id) { $0.bypassed = value } }))
                Spacer()
                channelPicker("Step channels", active: Set(step.channels)) { model.retarget(step.id, channels: $0) }
            }
            ForEach(step.ranges.indices, id: \.self) { i in
                let span = step.ranges[i]
                Text(model.description(of: span)).monospacedDigit().font(.callout)
                    .accessibilityLabel("Range \(i + 1), source frames \(span.lowerBound) to \(span.upperBound - 1), \(span.count) frames")
            }
            HStack {
                Button("Use Selection") {
                    modify(step.id) { $0.ranges = [model.selection] }
                }.disabled(step.ranges == [model.selection])
                Button("Use Entire Clip") {
                    modify(step.id) { $0.ranges = [model.bounds] }
                }.disabled(step.ranges == [model.bounds])
            }
            if let issue = step.issue(rate: model.audio.sampleRate) {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            switch step.processor {
            case .plugin(let insert):
                Text(insert.descriptor.formatName)
                Button("Edit Plug-in…") { model.plugins(edit: true) }
            case .effect(let settings):
                if let effect = EffectDefinition(title: settings.title) {
                    let values = Binding(get: {
                        if let current = model.plan.steps.first(where: { $0.id == step.id }),
                           case .effect(let edited) = current.processor { return edited.values }
                        return settings.values
                    }, set: { next in
                        modify(step.id) { item in
                            var new = settings
                            new.values = next
                            item.processor = .effect(new)
                        }
                    })
                    if let kind = effect.envelope(for: settings.values) { EffectCurveEditor(kind: kind, values: values, drafts: model.drafts, host: .rack, step: step.id) }
                    let fields = effect.visibleParameters(for: step.channels.count, values: settings.values)
                    EffectParameterForm(host: .rack, effect: effect, parameters: fields, values: values, drafts: model.drafts,
                                        step: step.id, rate: model.audio.sampleRate)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
}
