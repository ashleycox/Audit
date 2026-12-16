import SwiftUI

struct FilesExportSettings: View {
    let defaults: UserDefaults
    @State private var editingDelivery = false
    @AppStorage("exportPathPattern") private var pattern = "{format}/{track_name}"
    @AppStorage("newM4AEncoding") private var newM4A = "aac"
    @AppStorage(ProjectListeningPreview.preferenceKey) private var projectPreviewAudio = false
    @State private var encoding = AudioEncoding.wave
    @State private var reveal: EncoderReveal?

    var body: some View {
        ScrollViewReader { proxy in
            form { id in proxy.scrollTo(id, anchor: .center) }
        }
    }

    private func form(scrollTo: @escaping (String) -> Void) -> some View {
        Form {
            Section("New documents") {
                SharedSetting("New M4A documents", pane: .files, key: "newM4AEncoding") {
                    Picker("New M4A documents", selection: $newM4A) {
                        Text("AAC").tag("aac")
                        Text("Apple Lossless").tag("alac")
                    }.accessibilityIdentifier("newM4AEncoding")
                }
            }
            Section("Project packages") {
                Toggle("Include listening preview in saved projects", isOn: $projectPreviewAudio)
                    .accessibilityIdentifier(ProjectListeningPreview.preferenceKey)
                Text("Finder can play up to eight seconds from the start of the saved mix. The excerpt travels with the project.")
                    .foregroundStyle(.secondary)
            }
            InterchangeSettings()
            Section("Multiple-format exports") {
                WorkingFolderField("Default output folder", key: "exportOutputFolder", defaults: defaults)
                TextField("Default file and folder pattern", text: $pattern)
                    .accessibilityIdentifier("exportPathPattern")
                Text("Use / for folders. For example, {format}/{track_name} groups tracks by format.").foregroundStyle(.secondary)
            }
            Section {
                ExportSetupView(options: nil)
            } header: { Text("Export setups") }
              footer: { Text("Use Export Multiple to save the checked formats, encoder settings, range and naming together.") }
            Section {
                Picker("File type", selection: $encoding) {
                    ForEach(AudioEncoding.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .accessibilityIdentifier("encoder.defaults.format")
                DefaultEncoderFields(encoding: encoding, defaults: defaults, reveal: reveal, pattern: pattern, scrollTo: scrollTo)
                    .id(encoding)
            } header: {
                Text("Default encoder options")
            } footer: {
                Text("These choices apply to new files and exports. Saving an opened file retains its source encoding where the file records it.")
            }
            Section("Delivery specification") {
                DeliverySettingsRow(format: encoding, defaults: defaults, editing: $editingDelivery)
                    .id(DeliverySpecification.key(encoding))
            }
        }
        .formStyle(.grouped)
        .defaultAppStorage(defaults)
        .onSettingsReveal { key in
            guard let format = AudioEncoding.allCases.first(where: {
                      let base = "encoder.defaults." + $0.rawValue
                      return key == base || key.hasPrefix(base + ".") || key == DeliverySpecification.key($0)
                  }) else { return }
            encoding = format
            if key == DeliverySpecification.key(format) { scrollTo(key) }
            reveal = EncoderOption.supported(by: format).first { key.hasSuffix("." + $0.id) }.map { EncoderReveal(field: $0.id) }
        }
    }
}

private struct DefaultEncoderFields: View {
    let defaults: UserDefaults
    let reveal: EncoderReveal?
    let scrollTo: (String) -> Void
    let pattern: String
    @AppStorage private var profileData: Data
    @AppStorage private var projectData: Data
    let encoding: AudioEncoding
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    init(encoding: AudioEncoding, defaults: UserDefaults, reveal: EncoderReveal?, pattern: String, scrollTo: @escaping (String) -> Void) {
        self.reveal = reveal
        self.pattern = pattern
        self.scrollTo = scrollTo
        self.defaults = defaults
        self.encoding = encoding
        _profileData = .init(wrappedValue: Data(), EncoderSettings.key(encoding), store: defaults)
        _projectData = .init(wrappedValue: Data(), ProjectEncoderOverrides.key(encoding), store: defaults)
    }

    var body: some View {
        // Resolve again for live changes in the parent window. Do not publish
        // inherited updates as edits to this project's encoder profile.
        let _ = navigation?.revision
        // Refresh the synthetic example on both app and project changes,
        // including reset or inheritance from a different settings window.
        let _ = (profileData, projectData)
        let settings = EncoderSettings.defaults(for: encoding, in: defaults)
        let binding = Binding(get: { EncoderSettings.defaults(for: encoding, in: defaults) },
                              set: { $0.save(in: defaults) })
        Group {
            let options = EncoderOption.supported(by: settings.encoding)
            let prerequisite = options.first { $0.id == reveal?.field }?.prerequisite(in: settings)
            if let prerequisite { Text(prerequisite.message).foregroundStyle(.secondary) }
            EncoderSettingsFields(settings: binding, prerequisite: prerequisite, reveal: reveal, scrollTo: scrollTo)
            DisclosureGroup("Example filename and channel mapping") {
                ExportConversionExample(settings: settings, pattern: pattern)
            }.accessibilityIdentifier("encoder.example")
            Menu("Reset One Option") {
                ForEach(options) { option in
                    if let navigation, let project = navigation.project {
                        let entry = SettingEntry(pane: .files, key: EncoderSettings.key(encoding) + "." + option.id,
                                                 label: option.label, factory: nil, keywords: option.keywords,
                                                 encoder: encoding, option: option)
                        Button(option.label) { navigation.reset([entry]) }.disabled(!project.overrides(entry))
                    } else {
                        Button(option.label) {
                            var current = binding.wrappedValue
                            option.reset(&current)
                            binding.wrappedValue = current
                        }.disabled(!option.changed(settings))
                    }
                }
            }.accessibilityIdentifier("encoder.defaults.resetOption")
        }
    }
}

private struct InterchangeSettings: View {
    @AppStorage("exchange.format") private var format = ProjectInterchange.Format.finalCut
    @AppStorage("exchange.render") private var render = ProjectInterchange.Render.clips
    @AppStorage("exchange.handles") private var handles = 2.0
    @AppStorage("exchange.rate") private var rate = 0

    var body: some View {
        Section("Timeline interchange") {
            Picker("Timeline format", selection: $format) {
                ForEach(ProjectInterchange.Format.allCases) { Text($0.title) }
            }.accessibilityIdentifier("exchange.format")
            Picker("Timeline audio", selection: $render) {
                ForEach(ProjectInterchange.Render.allCases) { Text($0.rawValue) }
            }.accessibilityIdentifier("exchange.render")
            TextField("Clip handles (seconds)", value: Binding(get: { handles }, set: { seconds in
                if seconds.isFinite, seconds >= 0, seconds * 768000 <= 1e14 { handles = seconds }
            }), format: .number).accessibilityIdentifier("exchange.handles")
            Picker("Timeline sample rate", selection: $rate) {
                Text("Project rate on export, 48000 Hz on import").tag(0)
                ForEach(ProjectInterchange.rates, id: \.self) { Text("\($0) Hz") }
            }.accessibilityIdentifier("exchange.rate")
            Text("Handles apply to editable clips. Choose complete sources separately for each export.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
