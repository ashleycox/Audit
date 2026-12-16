import SwiftUI

struct QuickRecordingPresetControls: View {
    let defaults: UserDefaults
    var loadSources: @Sendable () async throws -> ([InputChoice], CaptureSource?) = RecordingRouteFields.inventory
    @AppStorage private var savedLibrary: Data?
    @State private var request: EditRequest?
    @State private var confirmingDeletion = false
    private var library: QuickRecordingPresets { QuickRecordingPresets(in: defaults) }

    init(defaults: UserDefaults, loadSources: @escaping @Sendable () async throws -> ([InputChoice], CaptureSource?) = RecordingRouteFields.inventory) {
        self.defaults = defaults
        self.loadSources = loadSources
        _savedLibrary = AppStorage(QuickRecordingPresets.libraryKey, store: defaults)
    }

    var body: some View {
        // Observe the stored library so edits elsewhere refresh this picker, then decode the typed
        // presets from the recorder's preferences.
        let _ = savedLibrary
        let current = library
        if !current.entries.isEmpty {
            Picker("Default Quick Record preset", selection: Binding(get: { library.defaultID }, set: { id in
                guard let id else { return }
                var changed = library
                changed.select(id, in: defaults)
            })) {
                ForEach(current.entries) { Text($0.name).tag(Optional($0.id)) }
            }
            .accessibilityIdentifier(QuickRecordingPresets.libraryKey)
        }
        HStack(spacing: 8) {
            Button("New Preset…") { request = EditRequest() }.accessibilityIdentifier("quickRecording.newPreset")
            Button("Edit Preset…") { request = EditRequest(preset: current.defaultPreset) }
                .accessibilityIdentifier("quickRecording.editPreset").disabled(current.defaultPreset == nil)
            Button("Delete Preset…") { confirmingDeletion = true }
                .accessibilityIdentifier("quickRecording.deletePreset").disabled(current.defaultPreset == nil)
        }
        .sheet(item: $request) { entry in
            QuickRecordingPresetEditor(preset: entry.preset, defaults: defaults, loadSources: loadSources)
        }
        .alert("Delete recording preset?", isPresented: $confirmingDeletion, presenting: current.defaultPreset) { preset in
            Button("Delete Preset", role: .destructive) {
                var updated = library
                updated.delete(preset.id, in: defaults)
            }.accessibilityIdentifier("quickRecording.confirmDeletePreset")
            Button("Cancel", role: .cancel) {}
        } message: { preset in
            Text("Delete “\(preset.name)” from Quick Record. Recorded takes are kept.")
        }
    }

    private struct EditRequest: Identifiable {
        let id = UUID()
        var preset: QuickRecordingPreset?
    }
}

struct QuickRecordingPresetEditor: View {
    let preset: QuickRecordingPreset?
    let defaults: UserDefaults
    let loadSources: @Sendable () async throws -> ([InputChoice], CaptureSource?)
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var name: String
    @State private var route: RecordingRoute?
    @State private var rate: Int
    @State private var routeError: String?
    @State private var saveError: String?
    @State private var inputReady = false
    @State private var suggest: Bool
    @State private var trigger: CapturePlan.Trigger
    @State private var threshold: Double
    @State private var history: Double

    private var canUseRoute: Bool {
        guard let route else { return false }
        return route == preset?.route || (inputReady && routeError == nil)
    }

    init(preset: QuickRecordingPreset?, defaults: UserDefaults,
         loadSources: @escaping @Sendable () async throws -> ([InputChoice], CaptureSource?) = RecordingRouteFields.inventory) {
        self.preset = preset
        self.defaults = defaults
        self.loadSources = loadSources
        _name = State(initialValue: preset?.name ?? "")
        _route = State(initialValue: preset?.route)
        _rate = State(initialValue: preset?.rate ?? 48_000)
        _suggest = State(initialValue: preset?.suggestion != nil)
        _trigger = State(initialValue: preset?.suggestion?.trigger ?? .manual)
        _threshold = State(initialValue: preset?.suggestion?.thresholdDB ?? -36)
        _history = State(initialValue: preset?.suggestion?.historySeconds ?? 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(preset == nil ? "New Recording Preset" : "Edit Recording Preset").font(.title2)
            TextField("Name", text: $name).focused($nameFocused).accessibilityIdentifier("quickRecording.presetName")
            RecordingRouteFields(route: $route, error: $routeError, chooseAutomatically: false, preserveUnavailable: true,
                                 loadSources: loadSources, didLoad: { inputReady = true })
            Picker("Sample rate", selection: $rate) {
                ForEach(DocumentDefaults.rates, id: \.self) { Text("\($0, format: .number) Hz").tag($0) }
            }.accessibilityIdentifier("quickRecording.presetRate")
            Toggle("Suggest a trigger and history", isOn: $suggest).accessibilityIdentifier("quickRecording.suggest")
            if suggest {
                Picker("Suggested trigger", selection: $trigger) {
                    ForEach([CapturePlan.Trigger.manual, .level], id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("quickRecording.suggestTrigger")
                if trigger == .level {
                    TextField("Suggested threshold (dBFS)", value: $threshold, format: .number)
                        .accessibilityIdentifier("quickRecording.suggestThreshold")
                }
                TextField("Suggested history (seconds)", value: $history, format: .number)
                    .accessibilityIdentifier("quickRecording.suggestHistory")
                Text("Choose Load Trigger in Quick Recording to use this suggestion. Quick Record still starts immediately.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = saveError ?? routeError { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(preset == nil ? "Create Preset" : "Save Preset", action: save)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("quickRecording.savePreset")
                    .disabled(!canUseRoute || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(minWidth: 400)
        .background(Color(nsColor: .windowBackgroundColor))
        .shortcutScope("Recording Preset")
        .defaultFocus($nameFocused, true)
        .onChange(of: name) { saveError = nil }
        .onChange(of: route) { saveError = nil }
        .onChange(of: rate) { saveError = nil }
    }

    private func save() {
        guard canUseRoute, let route else { return }
        let suggestion = suggest ? QuickRecordingPreset.Suggestion(trigger: trigger, thresholdDB: threshold, historySeconds: history) : nil
        let value = QuickRecordingPreset(id: preset?.id ?? UUID(), name: name, route: route, rate: rate, suggestion: suggestion)
        do {
            var library = QuickRecordingPresets(in: defaults)
            try library.save(value, editing: preset != nil, in: defaults)
            dismiss()
        } catch { saveError = error.localizedDescription }
    }
}
