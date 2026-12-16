import AppKit
import AVFAudio
import CoreAudioKit
import Observation
import SwiftUI

@MainActor
final class PluginWindows {
    static let shared = PluginWindows()
    private var windows: [UUID: NSWindowController] = [:]
    private var closeActions: [UUID: () -> Void] = [:]

    /// Live monitoring and an offline chain use the same window identity
    /// and recovery policy. Only vendor views need display recognition.
    static func audioUnitWindow(_ unit: AUAudioUnit, custom: NSViewController?, title: String, owner: NSDocument?) -> NSPanel {
        let controller = custom ?? ShortcutSurface.hosting(AudioUnitParameters(unit: unit))
        let window = NSPanel(contentViewController: controller)
        window.styleMask = [.titled, .resizable, .closable, .utilityWindow]
        window.isFloatingPanel = true
        window.identifier = .init("AUdit.Surface." + title)
        if custom != nil { AUPluginDisplayReader.install(in: window) }
        if window.frame.width < 120 || window.frame.height < 100 {
            window.setContentSize(NSSize(width: 540, height: 400))
        }
        RelatedDocumentWindows.shared.attach(window, to: owner, title: title)
        window.center()
        return window
    }

    func edit(_ chain: [PluginInsert], title: String, owner: NSDocument?, parent: NSWindow? = nil, preview: PluginAudition? = nil,
              channelInserts: Bool = false, master: Bool = false, defaults: UserDefaults = .standard, onClose: (() -> Void)? = nil, commit: @escaping ([PluginInsert]) -> Void) {
        // Destructive selection edits belong to the originating document,
        // even when a project had to prepare its audio asynchronously.
        // Track and master inserts remain available alongside the mixer.
        let editors = owner?.windowControllers.compactMap { $0.window as? DocumentWindow } ?? []
        let document = parent ?? editors.first(where: \.isKeyWindow) ?? editors.first
        if preview != nil, document == nil || document?.attachedSheet != nil { return }
        let controller = controller(for: chain, title: title, preview: preview, channelInserts: channelInserts,
                                    master: master, defaults: defaults, onClose: onClose, commit: commit)
        guard let panel = controller.window as? NSPanel else { return }
        if let floating = controller as? PluginEditorController, preview == nil,
           let owner, RelatedDocumentWindows.shared.document(for: floating.returnTo) !== owner {
            floating.returnTo = document
        }
        if preview != nil, let document {
            AudioEditSheet.present(panel, on: document) { [weak panel] in panel?.close() }
        } else {
            RelatedDocumentWindows.shared.attach(panel, to: owner, title: title)
            panel.center()
            controller.showWindow(nil)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func controller(for chain: [PluginInsert], title: String, preview: PluginAudition? = nil,
                    channelInserts: Bool = false, master: Bool = false, defaults: UserDefaults = .standard, onClose: (() -> Void)? = nil, commit: @escaping ([PluginInsert]) -> Void) -> NSWindowController {
        let id = UUID(), model = ChainEditor(chain: chain, preview: preview, channelInserts: channelInserts, defaults: defaults)
        let panel = NSPanel()
        model.chainPanel = panel
        panel.title = title
        panel.styleMask = preview == nil ? [.titled, .closable, .resizable, .utilityWindow] : [.titled, .resizable]
        panel.isFloatingPanel = preview == nil
        panel.contentViewController = ShortcutSurface.hosting(ChainView(model: model, defaults: defaults) {
            commit(model.savedChain())
            model.dismiss()
        }.defaultAppStorage(defaults).shortcutScope(preview != nil ? "Selection Plug-in Chain" : (master ? "Master Effects" : "Track Effects")))
        panel.setContentSize(NSSize(width: 560, height: preview == nil ? 460 : 394))
        let controller = PluginEditorController(window: panel)
        if preview == nil { controller.returnTo = NSApp.keyWindow }
        windows[id] = controller
        closeActions[id] = onClose
        panel.isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(self, selector: #selector(didClose(_:)), name: NSWindow.willCloseNotification, object: panel)
        return controller
    }

    @objc private func didClose(_ note: Notification) {
        guard let panel = note.object as? NSWindow, let id = windows.first(where: { $0.value.window === panel })?.key else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: panel)
        windows.removeValue(forKey: id)
        closeActions.removeValue(forKey: id)?()
    }
}

/// Floating insert and AU windows leave the invoking control mounted.
/// Closing an inactive panel must not foreground its document or another
/// editor, especially when a vendor view finishes loading in the background.
@MainActor
private final class PluginEditorController: NSWindowController, NSWindowDelegate {
    weak var returnTo: NSWindow? {
        didSet { window?.delegate = self }
    }

    func windowWillClose(_ notification: Notification) {
        guard window?.isKeyWindow == true, let returnTo, returnTo.isVisible,
              returnTo.attachedSheet == nil else { return }
        returnTo.makeKeyAndOrderFront(nil)
    }
}

@MainActor @Observable
private final class ChainEditor {
    @ObservationIgnored weak var chainPanel: NSPanel?
    var chain: [PluginInsert]
    var selected: UUID?
    var message: String?
    var working = false
    let preview: PluginAudition?
    let channelInserts: Bool
    var listening: ComparisonOptions
    var status = ComparisonStatus()
    var mode: EffectAudition.Mode?
    var previewing: Bool { mode != nil }
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private let playback = AuditionPlayback()
    @ObservationIgnored var units: [UUID: AVAudioUnit] = [:]
    @ObservationIgnored private var editors: [UUID: NSWindowController] = [:]
    init(chain: [PluginInsert], preview: PluginAudition?, channelInserts: Bool, defaults: UserDefaults) {
        listening = ComparisonOptions(defaults: defaults)
        self.channelInserts = channelInserts
        self.chain = chain
        self.preview = preview
        selected = chain.first?.id
    }

    func stopPreview() {
        previewTask?.cancel()
        playback.player.stop()
        mode = nil
        status = ComparisonStatus()
    }

    func dismiss() {
        guard let panel = chainPanel else { return }
        stopPreview()
        if let parent = panel.sheetParent { parent.endSheet(panel) }
        else { panel.close() }
    }

    func play(_ choice: EffectAudition.Mode) {
        guard let preview else { return }
        let continuing = previewing && listening.follow
        // Capture the current preview position before rebuilding the playback source. A dry or wet
        // switch can resume at the matching point in the passage.
        let switchTime = playback.position
        previewTask?.cancel()
        let chain = savedChain(), context = listening.context, options = listening
        message = nil
        mode = choice
        let name = choice == .original ? "Original" : "Plug-ins"
        status.preparing = name
        previewTask = Task {
            do {
                var gain = choice == .original ? "Reference" : "No match"
                var output = try await preview.render(original: choice == .original, context: context, chain: chain, tail: options.tail)
                if choice == .processed && options.match {
                    let reference = try await preview.render(original: true, context: context, chain: chain)
                    (output, gain) = try await AuditionPlayback.matching(output, to: reference, basis: options.basis)
                }
                try Task.checkCancellation()
                try playback.start(output, continuing: continuing, loop: preview.options.loop, fallbackTime: switchTime)
                let range = preview.options.range(count: preview.audio.frameCount, rate: preview.audio.sampleRate, playhead: preview.playhead)
                status.started(name, range: range, gain: gain, count: output.frameCount)
                while playback.player.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                if !Task.isCancelled { stopPreview() }
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
                stopPreview()
            }
        }
    }

    func close() {
        chainPanel = nil
        stopPreview()
        for controller in editors.values { controller.close() }
        editors.removeAll()
    }

    func savedChain() -> [PluginInsert] {
        chain.map { original in
            var edited = original
            if let unit = units[original.id]?.auAudioUnit {
                // Capture state from the editor's live Audio Unit when the chain is saved or
                // auditioned. Parameter addresses cover controls exposed separately by its
                // parameter tree.
                if let state = unit.fullStateForDocument ?? unit.fullState {
                    edited.state = try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
                }
                for p in unit.parameterTree?.allParameters ?? [] { edited.parameters[String(p.address)] = Double(p.value) }
            }
            return edited
        }
    }

    func open(_ insert: PluginInsert, vendor: Bool) async {
        working = true
        defer { working = false }
        do {
            if insert.descriptor.vstPath != nil {
                let owner = RelatedDocumentWindows.shared.document(for: chainPanel)
                let saved = try await VSTWorker.edit(insert, vendor: vendor, window: HostedEditorWindow(owner))
                if chainPanel != nil, let index = chain.firstIndex(where: { $0.id == saved.id }) { chain[index] = saved }
                return
            }
            let unit: AVAudioUnit
            if let existing = units[insert.id] { unit = existing }
            else { unit = try await PluginRenderer.instantiate(insert); units[insert.id] = unit }
            let custom = vendor ? await unit.auAudioUnit.requestViewController() : nil
            // Resolve only the originating chain, even if the user switched
            // documents or removed this insert while its view loaded.
            guard let chainPanel, chain.contains(where: { $0.id == insert.id }) else { return }
            let owner = RelatedDocumentWindows.shared.document(for: chainPanel)
            let window = PluginWindows.audioUnitWindow(unit.auAudioUnit, custom: custom, title: insert.descriptor.name, owner: owner)
            let wc = PluginEditorController(window: window)
            wc.returnTo = chainPanel
            editors[insert.id]?.close()
            editors[insert.id] = wc
            wc.showWindow(nil)
            window.makeKeyAndOrderFront(nil)
        } catch is CancellationError {
            // Closing a vendor editor without accepting is a normal exit.
        } catch { message = error.localizedDescription }
    }
}

struct PluginAudition: Sendable {
    let audio: AudioClip
    let channels: [Int]
    var target: String?
    var passage: TimelinePassage?
    var playhead: Int = 0
    var options = EffectPreviewOptions()

    @concurrent func render(original: Bool, context: Bool, chain: [PluginInsert], tail: ComparisonOptions.Tail = .limit) async throws -> AudioClip {
        var options = options
        options.tail = tail
        if let passage {
            return try await passage.preview(inContext: context, original: original, name: "Preview", options: options, playhead: playhead) {
                try await PluginRenderer.render($0, inserts: chain, includeTails: tail == .include)
            }
        }
        let range = options.range(count: audio.frameCount, rate: audio.sampleRate, playhead: playhead)
        let slice = audio.sliced(range)
        // A later preview must hear the same filter history and delay returns as Apply.
        // The unprocessed comparison only needs the requested frames.
        let input = try await ChannelEditing.selected(original ? slice : audio, channels: channels)
        let result = original ? input : try await PluginRenderer.render(input, inserts: chain, includeTails: tail == .include, within: range)
        return try await ChannelEditing.audition(result, channels: channels, sourceCount: audio.channelCount, alongside: context ? slice : nil)
    }

    var channelLabel: String {
        if let target { return target }
        if audio.channelCount == 2 && channels == [0] { return StereoEditTarget.left.title }
        if audio.channelCount == 2 && channels == [1] { return StereoEditTarget.right.title }
        if channels.count == audio.channelCount { return audio.channelCount == 2 ? "Both channels" : "All channels" }
        return "Channels " + channels.map { String($0 + 1) }.joined(separator: ", ")
    }
}

private struct ChainView: View {
    @Bindable var model: ChainEditor
    let defaults: UserDefaults
    let commit: () -> Void
    @State private var adding = false
    private var index: Int? { model.chain.firstIndex { $0.id == model.selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let preview = model.preview {
                Text("Selection Plug-in Chain").font(.headline).accessibilityAddTraits(.isHeader)
                LabeledContent("Apply to", value: preview.channelLabel).accessibilityElement(children: .combine)
            }
            List(selection: $model.selected) {
                ForEach($model.chain) { $insert in
                    HStack {
                        Toggle("Enable " + insert.descriptor.name, isOn: Binding(get: { !insert.bypassed }, set: { insert.bypassed = !$0 }))
                            .labelsHidden()
                            .accessibilityLabel(insert.descriptor.name)
                            .accessibilityHint(insert.descriptor.formatName)
                        Text(insert.descriptor.name).accessibilityHidden(true)
                        Spacer()
                        Text(insert.descriptor.formatName).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.tag(insert.id)
                }
            }
            .overlay {
                if model.chain.isEmpty {
                    Text("Choose Add Effect to start a chain.").foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Plug-ins").shortcutField("Plug-ins")
            .disabled(model.working)
            HStack {
                Button("Add Effect…", systemImage: "plus") { adding = true }
                Button("Remove", systemImage: "minus") {
                    if let index { model.chain.remove(at: index); model.selected = model.chain.isEmpty ? nil : model.chain[min(index, model.chain.count - 1)].id }
                }.disabled(index == nil)
                Button("Move Up", systemImage: "chevron.up") { if let index, index > 0 { model.chain.swapAt(index, index - 1) } }
                    .disabled((index ?? 0) < 1).labelStyle(.iconOnly).accessibilityIdentifier("Move Up")
                Button("Move Down", systemImage: "chevron.down") { if let index, index + 1 < model.chain.count { model.chain.swapAt(index, index + 1) } }
                    .disabled(index == nil || index == model.chain.count - 1).labelStyle(.iconOnly).accessibilityIdentifier("Move Down")
            }.disabled(model.working)
            if model.channelInserts, let index {
                let id = model.chain[index].id
                Picker("Process channels", selection: Binding(get: {
                    model.chain.first(where: { $0.id == id })?.channelTarget ?? .both
                }, set: { value in
                    if let i = model.chain.firstIndex(where: { $0.id == id }) {
                        model.chain[i].channelTarget = value == .both ? nil : value
                    }
                })) {
                    ForEach(StereoEditTarget.allCases, id: \.self) { Text($0.title).tag($0) }
                }.accessibilityIdentifier("plugInChain.insertChannel").disabled(model.working)
            }
            HStack {
                Button("Open Plug-in Editor") { open(nil) }.disabled(index == nil)
                Button("Parameters…") { open(false) }.disabled(index == nil)
            }.disabled(model.working)
            if let message = model.message { EffectDependencyWarning(text: message).textSelection(.enabled) }
            Divider()
            if let preview = model.preview {
                AuditionComparisonControls(scope: "Selection Plug-in Chain", previewID: "plugInChain.preview",
                    mode: model.mode, options: $model.listening, detail: model.status,
                    available: model.chain.contains { !$0.bypassed }, originalAvailable: true, busy: model.working, measurement: {
                        let context = model.listening.context, chain = model.savedChain(), tail = model.listening.tail
                        let loudness = defaults.object(forKey: PreviewMeasurements.loudnessKey) as? Bool ?? true
                        return {
                            let original = try await preview.render(original: true, context: context, chain: chain)
                            let processed = try await preview.render(original: false, context: context, chain: chain, tail: tail)
                            return try await PreviewMeasurements.measure(original: original, processed: processed, includeLoudness: loudness)
                        }
                    }, play: { model.play($0 ? .original : .processed) }, stop: model.stopPreview)
                    .onChange(of: model.listening) { if let mode = model.mode { model.play(mode) } }
                if preview.passage != nil || preview.channels.count != preview.audio.channelCount {
                    Toggle(preview.passage == nil ? "Preview with other channels" : "Preview with project mix", isOn: $model.listening.context)
                        .accessibilityIdentifier("plugInChain.previewContext")
                }
            }
            ProcessingActions(cancel: model.dismiss) {
                if model.working { ProgressView().controlSize(.small).accessibilityLabel("Opening plug-in") }
            } primary: {
                Button(model.preview == nil ? "Save Inserts" : "Apply to Audio", action: commit)
                    .accessibilityIdentifier("Apply")
                    .disabled(model.working || (model.preview != nil && !model.chain.contains { !$0.bypassed }))
            }
        }
        .onChange(of: model.chain) { model.stopPreview(); model.message = nil }
        .onDisappear { model.close() }
        .padding(16).frame(minWidth: 460, minHeight: 300)
        .sheet(isPresented: $adding) {
            PluginPicker { item in
                let insert = PluginInsert(descriptor: item)
                model.chain.append(insert)
                model.selected = insert.id
                adding = false
            } close: { adding = false }
        }
    }
    private func open(_ vendor: Bool?) {
        guard let index else { return }
        let insert = model.chain[index]
        Task { await model.open(insert, vendor: vendor ?? EffectPreferences.vendorEditor(insert.descriptor, defaults: defaults)) }
    }
}

struct AudioUnitParameters: View {
    let unit: AUAudioUnit
    @State private var drafts = ProcessingDrafts()
    /// Audio Units may publish the same name for several bands or
    /// channels. Preserve both old ordinal IDs per row, even with just
    /// one adjustable field in the reading order.
    private var controls: [ParameterRow] {
        var count = [String: Int]()
        return (unit.parameterTree?.allParameters ?? []).compactMap { parameter in
            guard parameter.maxValue > parameter.minValue,
                  parameter.minValue.isFinite, parameter.maxValue.isFinite else { return nil }
            let name = parameter.displayName
            let ordinal = count[name, default: 0]
            count[name] = ordinal + 2
            return ParameterRow(parameter: parameter, drafts: drafts, ordinal: ordinal)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let rows = controls
                if rows.isEmpty { Text("This plug-in publishes no parameters.") }
                ForEach(rows, id: \.parameter.address) { row in row }
            }.padding(16)
        }.frame(minWidth: 410, minHeight: 240)
    }
}

private struct ParameterRow: View {
    let parameter: AUParameter
    let drafts: ProcessingDrafts
    private let sliderID: String
    private let fieldID: String
    @State private var value: Double
    @State private var opening: Double
    init(parameter: AUParameter, drafts: ProcessingDrafts, ordinal: Int) {
        self.parameter = parameter
        let name = parameter.displayName
        sliderID = ordinal == 0 ? name : name + " (" + String(ordinal + 1) + ")"
        fieldID = name + " (" + String(ordinal + 2) + ")"
        self.drafts = drafts
        _opening = State(initialValue: Double(parameter.value))
        _value = State(initialValue: Double(parameter.value))
    }

    private var title: String {
        let suffix: String? = switch parameter.unit {
        case .hertz: "Hz"
        case .decibels: "dB"
        case .seconds: "s"
        case .milliseconds: "ms"
        case .percent: "%"
        case .cents: "cents"
        case .degrees: "degrees"
        default: parameter.unitName
        }
        guard let suffix, !suffix.isEmpty else { return parameter.displayName }
        return parameter.displayName + " (" + suffix + ")"
    }

    var body: some View {
        let control = EffectParameter("au." + String(parameter.address), title,
                                      Double(parameter.minValue)...Double(parameter.maxValue), opening)
        let binding = Binding<Double>(get: { value }, set: { next in
            drafts[nil, control.id] = nil
            guard next.isFinite, control.range.contains(next) else { return }
            parameter.value = AUValue(next)
            value = Double(parameter.value)
        })
        VStack(alignment: .leading, spacing: 4) {
            Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            HStack {
                ParameterScale(parameter: control, value: binding).slider
                ProcessingNumber(parameter: control, value: binding, drafts: drafts, step: nil,
                                 identifier: fieldID, sliderID: sliderID)
                ParameterReset(label: title, id: control.id, changed: drafts[nil, control.id] != nil || opening != value) {
                    binding.wrappedValue = opening
                }.helpTag("Restore the value when this window opened.")
            }
            if drafts[nil, control.id] != nil { EffectDependencyWarning(text: control.inputHint).font(.callout) }
        }.disabled(!parameter.flags.contains(.flag_IsWritable))
    }
}
