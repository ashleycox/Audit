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

    func edit(_ chain: [PluginInsert], title: String, owner: NSDocument?, preview: PluginAudition? = nil,
              channelInserts: Bool = false, master: Bool = false, defaults: UserDefaults = .standard, onClose: (() -> Void)? = nil, commit: @escaping ([PluginInsert]) -> Void) {
        let controller = controller(for: chain, title: title, preview: preview, channelInserts: channelInserts, master: master, defaults: defaults, onClose: onClose, commit: commit)
        if let panel = controller.window {
            RelatedDocumentWindows.shared.attach(panel, to: owner, title: title)
        }
        controller.window?.center()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func controller(for chain: [PluginInsert], title: String, preview: PluginAudition? = nil,
                    channelInserts: Bool = false, master: Bool = false, defaults: UserDefaults = .standard, onClose: (() -> Void)? = nil, commit: @escaping ([PluginInsert]) -> Void) -> NSWindowController {
        let id = UUID(), model = ChainEditor(chain: chain, preview: preview, channelInserts: channelInserts, defaults: defaults)
        let panel = NSPanel()
        model.chainPanel = panel
        panel.title = title
        panel.styleMask = [.titled, .closable, .resizable, .utilityWindow]
        panel.isFloatingPanel = true
        panel.contentViewController = ShortcutSurface.hosting(ChainView(model: model, defaults: defaults) { [weak self, weak panel] in
            commit(model.savedChain())
            panel?.close()
            self?.windows[id] = nil
        }.defaultAppStorage(defaults).shortcutScope(preview != nil ? "Selection Plug-in Chain" : (master ? "Master Effects" : "Track Effects")))
        panel.setContentSize(NSSize(width: 560, height: 460))
        let controller = NSWindowController(window: panel)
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

    func audition() {
        if previewing { stopPreview() }
        else { play(.processed) }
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
                if let index = chain.firstIndex(where: { $0.id == saved.id }) { chain[index] = saved }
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
            let wc = NSWindowController(window: window)
            editors[insert.id]?.close()
            editors[insert.id] = wc
            wc.showWindow(nil)
            window.makeKeyAndOrderFront(nil)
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
        let input = try await ChannelEditing.selected(slice, channels: channels)
        let result = original ? input : try await PluginRenderer.render(input, inserts: chain, includeTails: tail == .include && range.upperBound == audio.frameCount)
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
                LabeledContent("Apply to", value: preview.channelLabel).accessibilityElement(children: .combine)
                AuditionComparisonControls(mode: model.mode, options: $model.listening, detail: model.status,
                    available: !model.working && model.chain.contains { !$0.bypassed }, measurement: {
                        let context = model.listening.context, chain = model.chain
                        let loudness = defaults.object(forKey: PreviewMeasurements.loudnessKey) as? Bool ?? true
                        return {
                            let original = try await preview.render(original: true, context: context, chain: chain)
                            let processed = try await preview.render(original: false, context: context, chain: chain)
                            return try await PreviewMeasurements.measure(original: original, processed: processed, includeLoudness: loudness)
                        }
                    }) {
                    model.play(model.mode == .processed ? .original : .processed)
                }.onChange(of: model.listening) { if let mode = model.mode { model.play(mode) } }
                if preview.passage != nil || preview.channels.count != preview.audio.channelCount {
                    Toggle(preview.passage == nil ? "Preview with other channels" : "Preview with project mix", isOn: $model.listening.context)
                        .accessibilityIdentifier("plugInChain.previewContext")
                }
            }
            List(selection: $model.selected) {
                ForEach($model.chain) { $insert in
                    HStack {
                        Toggle("Enable " + insert.descriptor.name, isOn: Binding(get: { !insert.bypassed }, set: { insert.bypassed = !$0 }))
                            .labelsHidden()
                        Text(insert.descriptor.name)
                        Spacer()
                        Text(insert.descriptor.formatName).foregroundStyle(.secondary)
                    }.tag(insert.id)
                }
            }
            HStack {
                Button("Add Effect…", systemImage: "plus") { adding = true }
                Button("Remove", systemImage: "minus") {
                    if let index { model.chain.remove(at: index); model.selected = model.chain.isEmpty ? nil : model.chain[min(index, model.chain.count - 1)].id }
                }.disabled(index == nil)
                Button("Move Up", systemImage: "chevron.up") { if let index, index > 0 { model.chain.swapAt(index, index - 1) } }
                    .disabled((index ?? 0) < 1).labelStyle(.iconOnly)
                Button("Move Down", systemImage: "chevron.down") { if let index, index + 1 < model.chain.count { model.chain.swapAt(index, index + 1) } }
                    .disabled(index == nil || index == model.chain.count - 1).labelStyle(.iconOnly)
            }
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
                }.accessibilityIdentifier("plugInChain.insertChannel")
            }
            HStack {
                Button("Open Plug-in Editor") { open(nil) }.disabled(index == nil)
                Button("Parameters…") { open(false) }.disabled(index == nil)
                if model.preview != nil {
                    Button(model.previewing ? "Stop Preview" : "Preview", action: model.audition)
                        .accessibilityIdentifier("plugInChain.preview")
                        .disabled(!model.previewing && !model.chain.contains { !$0.bypassed })
                }
                Spacer()
                Button(model.preview == nil ? "Save Inserts" : "Apply to Audio", action: commit)
                    .accessibilityIdentifier("Apply").keyboardShortcut(.defaultAction)
                    .disabled(model.preview != nil && !model.chain.contains { !$0.bypassed })
            }.disabled(model.working)
            if let message = model.message { Text(message).foregroundStyle(.red).textSelection(.enabled) }
        }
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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(unit.parameterTree?.allParameters ?? [], id: \.address) { parameter in
                    ParameterRow(parameter: parameter)
                }
            }.padding(16)
        }.frame(minWidth: 380, minHeight: 240)
    }
}

private struct ParameterRow: View {
    let parameter: AUParameter
    @State private var value: Double
    init(parameter: AUParameter) { self.parameter = parameter; _value = State(initialValue: Double(parameter.value)) }
    var body: some View {
        if parameter.maxValue > parameter.minValue {
            HStack {
                Slider(value: $value, in: Double(parameter.minValue)...Double(parameter.maxValue)) { Text(parameter.displayName) }
                TextField(parameter.displayName, value: $value, format: .number.precision(.fractionLength(0...3))).frame(width: 72)
            }
            .disabled(!parameter.flags.contains(.flag_IsWritable))
            .onChange(of: value) { _, amount in
                parameter.value = min(parameter.maxValue, max(parameter.minValue, AUValue(amount)))
            }
        }
    }
}
