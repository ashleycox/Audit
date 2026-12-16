import AppKit
import SwiftUI

struct BuiltInStep: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var values: [String: Double]
    var bypassed = false
}

extension EffectDefinition {
    init?(title: String) {
        if let basic = WaveEffect(rawValue: title) { self = .basic(basic) }
        else if let catalog = CatalogEffect(rawValue: title) { self = .catalog(catalog) }
        else { return nil }
    }
    static var all: [Self] { WaveEffect.allCases.map(Self.basic) + CatalogEffect.allCases.map(Self.catalog) }
}

@MainActor
enum EffectChainWindow {
    static func show(_ editor: EditorSession, in parent: NSWindow? = NSApp.mainWindow, presetName: String? = nil) {
        guard let parent, parent.attachedSheet == nil, !editor.selection.isEmpty, !editor.isBusy else { return }
        editor.halt()
        let panel = NSPanel()
        panel.title = "Effect Chain"
        panel.contentViewController = ShortcutSurface.hosting(ChainForm(editor: editor, presetName: presetName) { [weak panel] in
            guard let panel else { return }
            panel.sheetParent?.endSheet(panel)
        }.defaultAppStorage(editor.defaults))
        AudioEditSheet.present(panel, on: parent)
    }

    @concurrent static func render(_ input: AudioClip, chain: [BuiltInStep], clipboard: AudioClip?) async throws -> AudioClip {
        var result = input
        // Each active effect receives the previous stage's audio. Check cancellation between
        // stages because preview, measurement and application share the renderer.
        for step in chain where !step.bypassed {
            try Task.checkCancellation()
            guard let effect = EffectDefinition(title: step.title) else { throw AudioEditError.invalidParameter }
            result = try await effect.render(result, values: step.values, clipboard: clipboard)
        }
        return result
    }
}

struct ChainForm: View {
    let editor: EditorSession
    private let presetName: String?
    @State private var opened = false
    let dismiss: () -> Void
    @State private var steps = [BuiltInStep]()
    @State private var selected: UUID?
    @State private var name = ""
    @State private var missingChains: [String] = []
    @State private var presets = [String: [BuiltInStep]]()
    @State private var audition: EffectAudition
    @State private var drafts = ProcessingDrafts()

    init(editor: EditorSession, presetName: String? = nil, dismiss: @escaping () -> Void) {
        self.presetName = presetName
        self.editor = editor
        self.dismiss = dismiss
        _audition = State(initialValue: EffectAudition(defaults: editor.defaults))
    }
    private var index: Int? { steps.firstIndex { $0.id == selected } }
    private var canReset: Bool {
        guard let index, let effect = EffectDefinition(title: steps[index].title) else { return false }
        return !effect.parameters(for: editor.selectedChannels.count).isEmpty
    }
    // A project passage may include tracks with different channel counts. The chain must be
    // valid for every target layout before any stage can be applied.
    private var targetChannelCounts: Set<Int> { editor.projectTarget?.channelCounts ?? [editor.selectedChannels.count] }
    private var active: Bool {
        let enabled = steps.filter { !$0.bypassed }
        return drafts.valid && !editor.isBusy && !editor.selection.isEmpty && !enabled.isEmpty && enabled.allSatisfy { step in
            guard let definition = EffectDefinition(title: step.title) else { return false }
            return !definition.changesFormat && targetChannelCounts.allSatisfy { definition.accepts(step.values, channels: $0) } &&
                definition.filterFormatIssue(step.values, rate: editor.clip.sampleRate) == nil &&
                (!definition.requiresClipboard(step.values) || (EditorSession.clipboard?.frameCount ?? 0) > 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Effect Chain").font(.headline).accessibilityAddTraits(.isHeader)
            HStack {
                Menu("Presets") {
                    ForEach(presets.keys.sorted(), id: \.self) { key in
                        Button(key) { load(key) }
                    }
                }.accessibilityIdentifier("Presets").disabled(presets.isEmpty)
                EffectPresetControls(kind: .chain, name: $name,
                                     valid: drafts.valid && ProjectEffectLibrary.validChain(steps),
                                     existing: { presets[$0] != nil || missingChains.contains($0) },
                                     writable: { ProjectEffectLibrary.writableChains(in: editor.defaults)[$0] != nil },
                                     save: save) { key in
                    ProjectEffectLibrary.removeChain(key, in: editor.defaults)
                    presets = ProjectEffectLibrary.chains(in: editor.defaults)
                }
            }
            EffectTargetReadout(editor: editor)
            if !missingChains.isEmpty {
                EffectDependencyWarning(text: "Cannot load " + missingChains.joined(separator: ", ") +
                                        ". Save a replacement chain or open the project in a compatible version.")
            }
            HSplitView {
                List(selection: $selected) {
                    ForEach(steps) { step in
                        Label(step.title, systemImage: !drafts.valid(step.id) ? "exclamationmark.triangle" : step.bypassed ? "circle" : "checkmark.circle")
                            .accessibilityValue(!drafts.valid(step.id) ? "Check parameters" : step.bypassed ? "Bypassed" : "Active")
                            .tag(step.id)
                    }
                }.frame(minWidth: 166).accessibilityLabel("Chain steps").shortcutField("Chain steps")
                ScrollView {
                    if let index, let effect = EffectDefinition(title: steps[index].title) {
                        let step = steps[index]
                        let values = Binding(get: { steps.first(where: { $0.id == step.id })?.values ?? step.values },
                                             set: { new in if let i = steps.firstIndex(where: { $0.id == step.id }) { steps[i].values = new } })
                        VStack(alignment: .leading, spacing: 12) {
                            if !effect.parameters(for: editor.selectedChannels.count).isEmpty {
                                HStack {
                                    StepPresets(effect: effect, defaults: editor.defaults, channels: editor.selectedChannels.count,
                                                values: step.values, valid: drafts.valid(step.id)) {
                                        drafts.clear(step.id)
                                        values.wrappedValue = $0
                                    }
                                }
                                .controlSize(.small).id(step.id)
                            }
                            Toggle("Bypass", isOn: Binding(get: { steps.first(where: { $0.id == step.id })?.bypassed ?? step.bypassed },
                                                          set: { new in if let i = steps.firstIndex(where: { $0.id == step.id }) { steps[i].bypassed = new } }))
                            if let kind = effect.envelope(for: values.wrappedValue) { EffectCurveEditor(kind: kind, values: values, drafts: drafts, host: .chain, step: step.id).id(step.id) }
                            if effect.requiresClipboard(step.values) && (EditorSession.clipboard?.frameCount ?? 0) == 0 {
                                Text("Copy a reference recording to use this step.")
                            }
                            let fields = effect.visibleParameters(for: editor.selectedChannels.count, values: values.wrappedValue)
                            EffectParameterForm(host: .chain, effect: effect, parameters: fields, values: values, drafts: drafts,
                                                step: step.id, rate: editor.clip.sampleRate)
                                .id(step.id)
                        }.padding(12)
                    } else {
                        Text(steps.isEmpty ? "Choose Add Effect to start a chain." : "Select a step to edit its parameters.")
                            .foregroundStyle(.secondary).padding()
                    }
                }.frame(minWidth: 320)
            }.frame(minHeight: 145, idealHeight: 220)
            HStack {
                Menu("Add Effect") {
                    ForEach(EffectDefinition.all.filter { effect in !effect.changesFormat && targetChannelCounts.allSatisfy { effect.supports(channels: $0) } }, id: \.title) { effect in
                        let issue = ProjectEffectLibrary.issue(effect, in: editor.defaults)
                        Button(issue.map { effect.title + " · " + $0 } ?? effect.title) {
                            let values = ProjectEffectLibrary.initial(effect, channels: editor.selectedChannels.count, in: editor.defaults)
                            let step = BuiltInStep(title: effect.title, values: values)
                            steps.append(step)
                            selected = step.id
                        }.disabled(issue != nil)
                    }
                }.accessibilityIdentifier("Add Effect").fixedSize()
                Button("Move Up") { if let index, index > 0 { steps.swapAt(index, index - 1) } }.disabled((index ?? 0) < 1)
                Button("Move Down") { if let index, index + 1 < steps.count { steps.swapAt(index, index + 1) } }.disabled(index == nil || index == steps.count-1)
                Button("Remove") { if let index { drafts.clear(steps[index].id); steps.remove(at: index); selected = steps.isEmpty ? nil : steps[min(index, steps.count - 1)].id } }.disabled(index == nil)
            }
            Divider()
            EffectPreviewContext(editor: editor, audition: audition, identifier: "effectChain.previewContext")
            AuditionComparisonControls(scope: "Effect Chain", previewID: "effectChain.preview",
                                       mode: audition.mode, options: $audition.listening, detail: audition.status,
                                       available: active, originalAvailable: !editor.isBusy && !editor.selection.isEmpty,
                                       measurement: measureComparison, play: { listen(original: $0) }, stop: audition.stop)
            if let problem = audition.error { EffectDependencyWarning(text: problem) }
            ProcessingActions(cancel: { audition.stop(); dismiss() }) {
                Button("Reset Step") {
                    guard let index, let effect = EffectDefinition(title: steps[index].title) else { return }
                    drafts.clear(steps[index].id)
                    steps[index].values = effect.defaults(channels: editor.selectedChannels.count)
                }.disabled(!canReset).accessibilityIdentifier("processing.resetAll")
            } primary: {
                Button("Apply Chain to Audio") {
                    guard active else { return }
                    let copy = steps, noise = clipboardForChain
                    let channels = editor.selectedChannels, count = editor.clip.channelCount
                    audition.stop()
                    editor.process(name: "Effect Chain") { source in
                        let profile = try await ChannelEditing.profile(noise, channels: channels, sourceCount: count)
                        return try await EffectChainWindow.render(source, chain: copy, clipboard: profile)
                    }
                    dismiss()
                }.accessibilityIdentifier("Apply Chain").disabled(!active)
            }
        }.padding(16).frame(minWidth: 570)
        .shortcutScope("Effect Chain")
        .onChange(of: drafts.valid) { if !drafts.valid { audition.stop() } }
        .onAppear {
            guard !opened else { return }
            opened = true
            presets = ProjectEffectLibrary.chains(in: editor.defaults)
            missingChains = ProjectEffectLibrary.missingChains(in: editor.defaults)
            if let presetName { load(presetName) }
        }.onChange(of: steps) { _, _ in
            guard audition.mode != nil else { return }
            if active { listen(original: audition.mode == .original, refreshing: true) } else { audition.stop() }
        }.onChange(of: audition.listening) { _, _ in if let mode = audition.mode { listen(original: mode == .original, refreshing: true) } }
        .onDisappear { audition.stop() }
    }

    /// Run Command uses the same validated library, target restrictions and
    /// project-local copy as a choice made directly in the Presets menu.
    private func load(_ key: String) {
        guard let saved = presets[key], ProjectEffectLibrary.validChain(saved) else {
            if !missingChains.contains(key) { missingChains.append(key) }
            return
        }
        drafts.clearAll()
        steps = saved
        selected = steps.first?.id
        name = key
        if ProjectPreferences.owner(of: editor.defaults) != nil {
            ProjectEffectLibrary.saveChain(saved, named: key, in: editor.defaults)
        }
    }

    private func save(_ key: String) {
        ProjectEffectLibrary.saveChain(steps, named: key, in: editor.defaults)
        presets = ProjectEffectLibrary.chains(in: editor.defaults)
        missingChains = ProjectEffectLibrary.missingChains(in: editor.defaults)
    }

    private var clipboardForChain: AudioClip? {
        steps.contains { !$0.bypassed && EffectDefinition(title: $0.title)?.requiresClipboard($0.values) == true }
            ? EditorSession.clipboard : nil
    }

    private func measureComparison() -> PreviewMeasurementView.Work {
        let chain = steps, noise = clipboardForChain, channels = editor.selectedChannels, count = editor.clip.channelCount
        let whole = chain.contains { !$0.bypassed && EffectDefinition(title: $0.title)?.needsFullSelectionForPreview($0.values) == true }
        return audition.comparison(editor: editor, needsFullSelection: whole, hasTail: chain.contains { !$0.bypassed && $0.values["tail"] == 1 }) { selected in
            let profile = try await ChannelEditing.profile(noise, channels: channels, sourceCount: count)
            return try await EffectChainWindow.render(selected, chain: chain, clipboard: profile)
        }
    }

    private func listen(original: Bool = false, refreshing: Bool = false) {
        let chain = steps, noise = clipboardForChain, channels = editor.selectedChannels, count = editor.clip.channelCount
        let whole = chain.contains { !$0.bypassed && EffectDefinition(title: $0.title)?.needsFullSelectionForPreview($0.values) == true }
        audition.play(original ? .original : .processed, editor: editor, needsFullSelection: !original && whole, refreshing: refreshing,
                      hasTail: !original && chain.contains { !$0.bypassed && $0.values["tail"] == 1 },
                      version: original ? "Original" : "Chain") { selected in
            if original { return selected }
            let profile = try await ChannelEditing.profile(noise, channels: channels, sourceCount: count)
            return try await EffectChainWindow.render(selected, chain: chain, clipboard: profile)
        }
    }
}
