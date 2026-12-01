import SwiftUI

struct FilesExportSettings: View {
    let defaults: UserDefaults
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
                Picker("New M4A documents", selection: $newM4A) {
                    Text("AAC").tag("aac")
                    Text("Apple Lossless").tag("alac")
                }.accessibilityIdentifier("newM4AEncoding")
            }
            Section("Project packages") {
                Toggle("Include listening preview in saved projects", isOn: $projectPreviewAudio)
                    .accessibilityIdentifier(ProjectListeningPreview.preferenceKey)
                Text("Finder can play up to eight seconds from the start of the saved mix. The excerpt travels with the project.")
                    .foregroundStyle(.secondary)
            }
            Section("Multiple-format exports") {
                WorkingFolderField("Default output folder", key: "exportOutputFolder", defaults: defaults)
                TextField("Default file and folder pattern", text: $pattern)
                    .accessibilityIdentifier("exportPathPattern")
                Text("Use / for folders. For example, {format}/{track_name} groups tracks by format.").foregroundStyle(.secondary)
            }
            Section {
                Picker("File type", selection: $encoding) {
                    ForEach(AudioEncoding.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .accessibilityIdentifier("encoder.defaults.format")
                DefaultEncoderFields(encoding: encoding, defaults: defaults, reveal: reveal, scrollTo: scrollTo)
                    .id(encoding)
            } header: {
                Text("Default encoder options")
            } footer: {
                Text("These choices apply to new files and exports. Saving an opened file retains its source encoding where the file records it.")
            }
        }
        .formStyle(.grouped)
        .defaultAppStorage(defaults)
        .onReceive(NotificationCenter.default.publisher(for: .settingsReveal)) { notification in
            guard let key = notification.userInfo?["key"] as? String,
                  let format = AudioEncoding.allCases.first(where: {
                      let base = "encoder.defaults." + $0.rawValue
                      return key == base || key.hasPrefix(base + ".")
                  }) else { return }
            encoding = format
            reveal = EncoderOption.supported(by: format).first { key.hasSuffix("." + $0.id) }.map { EncoderReveal(field: $0.id) }
        }
    }
}

private struct DefaultEncoderFields: View {
    let defaults: UserDefaults
    let reveal: EncoderReveal?
    let scrollTo: (String) -> Void
    @State private var settings: EncoderSettings

    init(encoding: AudioEncoding, defaults: UserDefaults, reveal: EncoderReveal?, scrollTo: @escaping (String) -> Void) {
        self.reveal = reveal
        self.scrollTo = scrollTo
        self.defaults = defaults
        _settings = State(initialValue: EncoderSettings.defaults(for: encoding, in: defaults))
    }

    var body: some View {
        Group {
            let options = EncoderOption.supported(by: settings.encoding)
            let prerequisite = options.first { $0.id == reveal?.field }?.prerequisite(in: settings)
            if let prerequisite { Text(prerequisite.message).foregroundStyle(.secondary) }
            EncoderSettingsFields(settings: $settings, prerequisite: prerequisite, reveal: reveal, scrollTo: scrollTo)
            Menu("Reset One Option") {
                ForEach(options) { option in
                    Button(option.label) { option.reset(&settings) }.disabled(!option.changed(settings))
                }
            }.accessibilityIdentifier("encoder.defaults.resetOption")
        }
        // Write this editor's values back to the defaults for the selected encoding. An
        // export window can use the shared controls with its own unsaved copy.
        .onChange(of: settings) { _, value in value.save(in: defaults) }
    }
}
