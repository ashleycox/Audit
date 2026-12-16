import SwiftUI

/// Reset buttons act on the format visible when the review is requested.
/// Include pinned values equal to the parent, since the reset also changes
/// whether subsequent edits to the parent will be inherited.
struct EncoderResetControls: View {
    let model: SettingsNavigation
    let format: AudioEncoding

    var body: some View {
        let _ = model.revision
        let entries = model.encoderEntries(for: format)
        let changed = entries.filter { model.changed($0) }
        HStack {
            Menu("Reset One Option") {
                ForEach(entries) { entry in
                    Button(entry.option?.label ?? entry.label) { model.requestReset([entry]) }
                        .disabled(!changed.contains { $0.key == entry.key })
                }
            }
            .accessibilityIdentifier("encoder.defaults.resetOption")
            Button("Reset This Format…") { model.requestReset(changed) }
                .accessibilityIdentifier("encoder.defaults.resetFormat")
                .helpTag("Review the encoder options for \(format.displayName). Delivery requirements are kept.")
        }
        .disabled(changed.isEmpty)
    }
}

extension SettingsNavigation {
    /// Use the same keys as individual search results. Filter out the
    /// format heading, which would otherwise clear the entire profile.
    func encoderEntries(for format: AudioEncoding) -> [SettingEntry] {
        EncoderOption.supported(by: format).map { option in
            SettingEntry(pane: .files, key: EncoderSettings.key(format) + "." + option.id,
                         label: format.displayName + " · " + option.label, factory: nil,
                         keywords: option.keywords, encoder: format, option: option)
        }
    }

    /// Compute dependencies against the complete proposed profile. A
    /// change to MP3 mode, for example, can expose a stored quality value
    /// without modifying that value or its inheritance.
    var encoderConsequences: [String] {
        var messages = [String]()
        for format in AudioEncoding.allCases {
            let options = pendingReset.filter { $0.encoder == format }.compactMap(\.option)
            guard !options.isEmpty else { continue }
            let current = EncoderSettings.defaults(for: format, in: defaults)
            let parent = project.map { EncoderSettings.defaults(for: format, in: $0.local) } ?? EncoderSettings(encoding: format)
            var proposed = current
            for option in options { option.copy(parent, &proposed) }
            for option in EncoderOption.supported(by: format) {
                let before = option.prerequisite(in: current)
                let after = option.prerequisite(in: proposed)
                guard before?.id != after?.id else { continue }
                let consequence = after == nil ? "becomes available" : "will be inactive"
                messages.append("\(format.displayName) · \(option.label) \(consequence) (\(option.value(proposed))).")
            }
        }
        return messages
    }
}
