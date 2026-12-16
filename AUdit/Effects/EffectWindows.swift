import AppKit
import SwiftUI

enum EffectDefinition: Sendable {
    case basic(WaveEffect)
    case catalog(CatalogEffect)

    var title: String {
        switch self { case .basic(let e): e.rawValue; case .catalog(let e): e.rawValue }
    }
    func parameters(for channels: Int) -> [EffectParameter] {
        switch self {
        case .basic(let e):
            e.parameters
        case .catalog(let e): e.parameters(channelCount: channels)
        }
    }
    var changesFormat: Bool {
        switch self { case .catalog(.resample), .catalog(.playbackRate): true; default: false }
    }

    // Basic and catalogue processors share this background entry point. The effect form and
    // ordered chain call it for the same definition.
    @concurrent func render(_ clip: AudioClip, values: [String: Double], clipboard: AudioClip?) async throws -> AudioClip {
        switch self {
        case .basic(let effect): return try await effect.render(clip, values: values, clipboard: clipboard)
        case .catalog(let effect): return try effect.render(clip, values: values, clipboard: clipboard)
        }
    }
}

@MainActor
enum EffectWindows {
    static func show(_ command: EditorCommand, for editor: EditorSession) {
        show(.basic(command == .normalize ? .normalize : (command == .noiseReduction ? .noise : .gain)), editor: editor)
    }

    static func show(_ effect: EffectDefinition, editor: EditorSession, in parent: NSWindow? = NSApp.mainWindow, presetName: String? = nil) {
        guard let parent, parent.attachedSheet == nil, !editor.selection.isEmpty, !editor.isBusy, effect.supports(channels: editor.selectedChannels.count) else { return }
        // Keep listening while choosing an effect. Preview takes over the transport.
        let panel = NSPanel()
        let view = EffectEditor(effect: effect, editor: editor, named: presetName) { [weak panel] in
            guard let panel else { return }
            panel.sheetParent?.endSheet(panel)
        }
        panel.contentViewController = ShortcutSurface.hosting(view.defaultAppStorage(editor.defaults))
        panel.title = effect.title
        AudioEditSheet.present(panel, on: parent)
    }
}

struct EffectEditor: View {
    let effect: EffectDefinition
    private let openedPreset: String?
    let editor: EditorSession
    let dismiss: () -> Void
    @State private var values: [String: Double]
    @State private var presets: [String: [String: Double]]
    @State private var presetName = ""
    @State private var presetProblem: String?
    @State private var drafts = ProcessingDrafts()
    @State private var audition: EffectAudition

    init(effect: EffectDefinition, editor: EditorSession, named: String?, audition: EffectAudition? = nil, dismiss: @escaping () -> Void) {
        _audition = State(initialValue: audition ?? EffectAudition(defaults: editor.defaults))
        self.effect = effect; self.editor = editor; self.dismiss = dismiss
        openedPreset = named
        let user = ProjectEffectLibrary.presets(effect, in: editor.defaults)
        let selected = named.flatMap { user[$0] ?? EffectPresetStore.factory(for: effect)[$0] }
        _presetProblem = State(initialValue: ProjectEffectLibrary.issue(effect, in: editor.defaults, named: named))
        _values = State(initialValue: ProjectEffectLibrary.initial(effect, channels: editor.selectedChannels.count,
                                                                  named: named, in: editor.defaults))
        _presetName = State(initialValue: selected == nil ? "" : named ?? "")
        _presets = State(initialValue: user)
    }

    private var showsSpectrum: Bool {
        switch effect { case .basic(.noise), .catalog(.spectrum), .catalog(.multiband), .catalog(.parametric): true; default: false }
    }

    private var isRestoration: Bool {
        if case .catalog(let tool) = effect { return tool.category == "Restoration" }
        return false
    }
    private var isNoiseReduction: Bool { if case .basic(.noise) = effect { true } else { isRestoration } }
    private var alternateNoiseLabel: String {
        if isRestoration { return values["noiseOnly"] == 1 ? "Restored Audio" : "Difference" }
        return values["noiseOnly"] == 1 ? "Reduced Audio" : "Removed Noise"
    }

    // Check every target channel count in a project, since tracks may have different
    // layouts. Clipboard and format constraints also gate application.
    private var valid: Bool {
        drafts.valid && presetProblem == nil && !needsWholeDocument && !editor.isBusy && !editor.selection.isEmpty &&
            (editor.projectTarget?.channelCounts ?? [editor.selectedChannels.count]).allSatisfy { effect.accepts(values, channels: $0) } &&
            filterFormatIssue == nil &&
            (!effect.requiresClipboard(values) || (EditorSession.clipboard?.frameCount ?? 0) > 0)
    }

    private var needsWholeDocument: Bool {
        effect.changesFormat && (editor.selection != 0..<editor.clip.frameCount || editor.selectedChannels.count != editor.clip.channelCount)
    }

    private var filterFormatIssue: String? { effect.filterFormatIssue(values, rate: editor.clip.sampleRate) }

    private var compact: Bool { if case .basic(.gain) = effect { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(effect.title).font(.headline).accessibilityAddTraits(.isHeader)
                if compact && editor.projectTarget == nil {
                    Spacer()
                    EffectTargetReadout(editor: editor).font(.callout)
                }
            }
            if presetProblem != nil || !effect.parameters(for: editor.selectedChannels.count).isEmpty { presetControls }
            if !compact || editor.projectTarget != nil { EffectTargetReadout(editor: editor) }
            if needsWholeDocument {
                HStack {
                    Text("Sample rate applies to every channel of the whole sound.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Select All and Continue") {
                        audition.stop()
                        editor.navigation.channelScope = nil
                        editor.select(0..<editor.clip.frameCount)
                    }
                    .disabled(editor.isBusy)
                }
            }
            if let presetProblem { EffectDependencyWarning(text: presetProblem) }
            if effect.requiresClipboard(values) {
                if (EditorSession.clipboard?.frameCount ?? 0) == 0 {
                    EffectDependencyWarning(text: "Copy a reference recording before applying this effect.")
                } else {
                    Label("Using the audio clipboard", systemImage: "waveform")
                }
            }
            if compact {
                // A gain field and a percentage do not need a scrolling
                // container or the height of a multi-band filter.
                EffectParameterForm(host: .effect(effect.title), effect: effect,
                                    parameters: effect.visibleParameters(for: editor.selectedChannels.count, values: values),
                                    values: $values, drafts: drafts, rate: editor.clip.sampleRate)
                readouts
            } else if !effect.parameters(for: editor.selectedChannels.count).isEmpty { parameterControls }
            Divider()
            EffectPreviewContext(editor: editor, audition: audition, identifier: "effect.previewContext")
            comparisonControls
            if isNoiseReduction {
                Button((audition.mode == .alternateNoiseOutput ? "Stop " : "Play ") + alternateNoiseLabel) {
                    if audition.mode == .alternateNoiseOutput { audition.stop() } else { preview(.alternateNoiseOutput) }
                }
                .accessibilityIdentifier("effect.previewComplementaryNoise")
                .disabled(!valid && audition.mode != .alternateNoiseOutput)
            }
            if let problem = audition.error { EffectDependencyWarning(text: problem) }
            ProcessingActions(cancel: { audition.stop(); dismiss() }) {
                if !effect.parameters(for: editor.selectedChannels.count).isEmpty {
                    Button("Reset") { recall(name: "", settings: [:]) }
                        .accessibilityIdentifier("processing.resetAll")
                        .helpTag("Restore the effect’s factory values.")
                }
            } primary: {
                Button("Apply to Audio") {
                    guard valid else { return }
                    audition.stop()
                    let settings = values, noise = effect.requiresClipboard(values) ? EditorSession.clipboard : nil, channels = editor.selectedChannels, sourceCount = editor.clip.channelCount
                    // A toolbar choice can bypass the Presets menu. Save
                    // the chosen definition separately from later tweaks.
                    if let openedPreset, openedPreset == presetName, ProjectPreferences.owner(of: editor.defaults) != nil,
                       let original = presets[openedPreset] ?? EffectPresetStore.factory(for: effect)[openedPreset] {
                        ProjectEffectLibrary.savePreset(original, named: openedPreset, for: effect, in: editor.defaults)
                    }
                    editor.defaults.set(settings, forKey: "effect.last." + effect.title)
                    editor.process(name: effect.title) { input in
                        let profile = try await ChannelEditing.profile(noise, channels: channels, sourceCount: sourceCount)
                        return try await effect.render(input, values: settings, clipboard: profile)
                    }
                    dismiss()
                }.accessibilityIdentifier("Apply").disabled(!valid)
            }
        }.padding(16).frame(minWidth: compact ? 476 : 500)
        .shortcutScope(effect.title)
        .onChange(of: drafts.valid) {
            if !drafts.valid && audition.mode != .original { audition.stop() }
        }
        .onChange(of: values) { _, _ in
            audition.invalidate()
            guard let mode = audition.mode, mode != .original else { return }
            if valid { preview(mode, refreshing: true) } else { audition.stop() }
        }.onChange(of: audition.listening) { _, _ in
            audition.invalidate()
            if let mode = audition.mode { preview(mode, refreshing: true) }
        }.onDisappear { audition.stop() }
    }

    private var processedLabel: String {
        isRestoration ? (values["noiseOnly"] == 1 ? "Difference" : "Restored Audio") :
            (isNoiseReduction ? (values["noiseOnly"] == 1 ? "Removed Noise" : "Reduced Audio") : "Processed")
    }

    private var comparisonControls: some View {
        @Bindable var audition = audition
        return AuditionComparisonControls(scope: effect.title, previewID: "effect.preview",
                                          mode: audition.mode, options: $audition.listening, detail: audition.status,
                                          available: valid, originalAvailable: !editor.isBusy && !editor.selection.isEmpty,
                                          measurement: { self.measureComparison() },
                                          play: { preview($0 ? .original : .processed) }, stop: audition.stop)
    }

    private var presetControls: some View {
        let factory = EffectPresetStore.factory(for: effect)
        return HStack {
            Menu("Presets") {
                Button("Reset Parameters") { recall(name: "", settings: [:]) }
                ForEach(Set(factory.keys).union(presets.keys).sorted(), id: \.self) { key in
                    Button(key) {
                        if let settings = presets[key] ?? factory[key] { recall(name: key, settings: settings) }
                    }
                }
            }.accessibilityIdentifier("Presets")
            EffectPresetControls(kind: .effect, name: $presetName,
                                 valid: drafts.valid && presetProblem == nil && effect.accepts(values, channels: editor.selectedChannels.count),
                                 existing: { ProjectEffectLibrary.writable(effect, in: editor.defaults)[$0] != nil },
                                 writable: { ProjectEffectLibrary.writable(effect, in: editor.defaults)[$0] != nil },
                                 save: save) { key in
                ProjectEffectLibrary.savePreset(nil, named: key, for: effect, in: editor.defaults)
                presets = ProjectEffectLibrary.presets(effect, in: editor.defaults)
            }
        }
    }

    private func save(_ name: String) {
        ProjectEffectLibrary.savePreset(values, named: name, for: effect, in: editor.defaults)
        presets = ProjectEffectLibrary.presets(effect, in: editor.defaults)
        presetName = name
    }

    @ViewBuilder private var readouts: some View {
        if case .basic(.gain) = effect, let decibels = values["value"], decibels.isFinite {
            LabeledContent("Amplitude", value: pow(10, decibels / 20).formatted(.percent.precision(.fractionLength(0...2))))
                .accessibilityElement(children: .combine)
        }
        if case .catalog(.autoGain) = effect, audition.mode == .processed, !audition.channelGains.isEmpty {
            DisclosureGroup("Preview gain by channel") {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(Array(audition.channelGains.enumerated()), id: \.offset) { index, gain in
                            let ch = editor.selectedChannels.indices.contains(index) ? editor.selectedChannels[index] + 1 : index + 1
                            if let gain, gain > 0 {
                                let percent = gain.formatted(.percent.precision(.fractionLength(1)))
                                let level = (20 * log10(gain)).formatted(.number.precision(.fractionLength(1)))
                                Text("Channel \(ch), \(percent), \(level) dB")
                            } else { Text("Channel \(ch), silence") }
                        }
                    }
                }.frame(maxHeight: 80)
            }.accessibilityIdentifier("effectAutoGain.readings")
        }
        if case .basic(let kind) = effect, kind == .fadeIn || kind == .fadeOut {
            let span = AudioEffects.FadeSpan(seconds: values["fadeDuration"] ?? 0, rate: editor.clip.sampleRate,
                                             frames: editor.selection.count, atEnd: kind == .fadeOut)
            if span.requested > span.range.count {
                Text("Fade shortened from \(span.requested) to \(span.range.count) frames to fit the selection.")
            } else {
                Text("Fade length: \(span.range.count) frames. Set duration to 0 for the whole selection.")
                    .foregroundStyle(.secondary)
            }
        }
        if case .basic(.normalize) = effect {
            SelectionPeakReadout(editor: editor)
        }
        if case .catalog(let catalog) = effect, catalog == .matchVolume || catalog == .loudness {
            LoudnessReadout(editor: editor, loudness: catalog == .loudness, settings: values)
        }
    }

    private var parameterControls: some View {
        let parameters = effect.visibleParameters(for: editor.selectedChannels.count, values: values)
        let kind = effect.envelope(for: values)
        let primaryCount = parameters.filter { !effect.additional($0.id) }.count
        let hasExtra = primaryCount < parameters.count
        var extras = kind == nil ? 6 : 245
        if case .basic(let operation) = effect {
            switch operation {
            case .normalize: extras += 78
            case .fadeIn, .fadeOut: extras += 80
            case .gain: extras += 36
            default: break
            }
        }
        if case .catalog(let e) = effect, e == .loudness || e == .matchVolume { extras += 114 }
        if showsSpectrum { extras += 60 }
        if hasExtra { extras += 44 }
        let height = min(390, CGFloat(primaryCount * 36 + extras))
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let kind { EffectCurveEditor(kind: kind, values: $values, drafts: drafts, host: .effect(effect.title)) }
                EffectParameterForm(host: .effect(effect.title), effect: effect, parameters: parameters,
                                    values: $values, drafts: drafts, rate: editor.clip.sampleRate)
                readouts
                if case .catalog(.offset) = effect { OffsetScanButton(editor: editor, settings: $values) }
                if case .basic(.pan) = effect { StereoBalanceInspector(editor: editor) }
                EffectResponseReadout(effect: effect, settings: values, rate: editor.clip.sampleRate, frames: editor.selection.count)
                if case .catalog(let kind) = effect, kind == .equalizer || kind == .parametric {
                    EqualizerBandInspector(editor: editor, effect: kind, settings: values)
                }
                if showsSpectrum {
                    EffectSpectrumInspector(editor: editor, fftSize: Int(exactly: values["fftSize"] ?? 1024) ?? 1024,
                                            currentPosition: values["profile"] == 1 ? values["time"] ?? 0 : nil)
                }
            }.padding(.vertical, 4).padding(.trailing, 4)
        }
        .frame(minHeight: min(86, height), idealHeight: height, maxHeight: .infinity)
        .layoutPriority(-1)
    }

    // Merge the preset over defaults for controls introduced after it was saved, and refresh
    // the audition if one is already running.
    private func recall(name: String, settings: [String: Double]) {
        guard effect.accepts(settings, channels: editor.selectedChannels.count) else {
            presetProblem = "Preset “\(name)” is incompatible. Choose another preset or reset the parameters."
            return
        }
        presetProblem = nil
        drafts.clearAll()
        values = effect.defaults(channels: editor.selectedChannels.count).merging(settings) { _, saved in saved }
        presetName = name
        if !name.isEmpty, ProjectPreferences.owner(of: editor.defaults) != nil {
            ProjectEffectLibrary.savePreset(settings, named: name, for: effect, in: editor.defaults)
        }
    }

    private func measureComparison() -> PreviewMeasurementView.Work {
        let settings = values, definition = effect, channels = editor.selectedChannels, count = editor.clip.channelCount
        let noise = definition.requiresClipboard(settings) ? EditorSession.clipboard : nil
        return audition.comparison(editor: editor, needsFullSelection: definition.needsFullSelectionForPreview(settings), hasTail: settings["tail"] == 1) { input in
            let profile = try await ChannelEditing.profile(noise, channels: channels, sourceCount: count)
            return try await definition.render(input, values: settings, clipboard: profile)
        }
    }
    private func preview(_ mode: EffectAudition.Mode, refreshing: Bool = false) {
        let processed = mode != .original
        let settings = mode == .alternateNoiseOutput ? values.merging(["noiseOnly": values["noiseOnly"] == 1 ? 0 : 1]) { _, new in new } : values
        let channels = editor.selectedChannels, count = editor.clip.channelCount
        let noise = processed && effect.requiresClipboard(settings) ? EditorSession.clipboard : nil
        let definition = effect
        audition.play(mode, editor: editor,
                      needsFullSelection: processed && effect.needsFullSelectionForPreview(settings), refreshing: refreshing, measureGain: processed && effect.title == CatalogEffect.autoGain.rawValue,
                      hasTail: processed && settings["tail"] == 1,
                      version: mode == .original ? "Original" : mode == .processed ? processedLabel : alternateNoiseLabel) { input in
            guard processed else { return input }
            let profile = try await ChannelEditing.profile(noise, channels: channels, sourceCount: count)
            return try await definition.render(input, values: settings, clipboard: profile)
        }
    }
}

/// Retain the system text colour for contrast in both appearances. The
/// symbol and the wording convey the warning independently of its colour.
struct EffectDependencyWarning: View {
    let text: String

    var body: some View {
        Label {
            Text(text).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .accessibilityElement(children: .combine)
    }
}
