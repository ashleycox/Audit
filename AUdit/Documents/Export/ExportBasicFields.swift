import SwiftUI

/// The common path edits one output. Collapsing an advanced job must never
/// silently narrow the checked formats, track selection or split intervals.
struct ExportBasicFields: View {
    @Bindable var options: MultipleExportOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if options.hasSingleOutput, let codec = options.selected.first, let settings = options.settings[codec] {
                Form {
                    LabeledContent("File name") {
                        TextField("File name", text: $options.fileName)
                            .labelsHidden().shortcutField("export.fileName")
                        Text("." + codec.fileExtension)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Extension " + codec.fileExtension)
                    }
                    ExportLocationField(options: options)
                    Picker("Format", selection: Binding(get: { codec }, set: options.selectFormat)) {
                        ForEach(AudioEncoding.allCases, id: \.self) { Text($0.exportName).tag($0) }
                    }.accessibilityIdentifier("export.format")
                    EncoderSettingsFields(settings: Binding(get: { options.settings[codec] ?? settings },
                                                            set: { options.settings[codec] = $0 }), compact: true)
                    ExportRangeFields(options: options, compact: true)
                }.formStyle(.columns)
                if case .timeline = options.source, options.scope == .selectedMix {
                    Text("Mix selected tracks").font(.callout)
                }
                if options.verifyExportedFiles {
                    Text("Verify exported files").font(.callout)
                }
                status
            } else {
                Text(options.outputCount).font(.headline)
                Text(options.reviewMessage).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                ExportLocationField(options: options)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let review = options.review, let row = review.rows.first {
            if let issue = row.issue {
                Text(issue).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if row.status != .ready || row.file.components.count > 1 || review.completed {
                // File conflicts can change the final name during preflight.
                // Announce the real target before the user chooses Export.
                Text((row.outcome?.status ?? row.status.rawValue) + " · " + row.relativePath)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
        } else if options.folder != nil || options.savedFolderUnavailable || (try? options.plan.get()) == nil {
            Text(options.reviewMessage).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
        }
    }
}

struct ExportLocationField: View {
    let options: MultipleExportOptions

    var body: some View {
        LabeledContent("Location") {
            Text(options.folder?.path(percentEncoded: false) ?? "Choose a folder")
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Choose…", action: options.chooseFolder)
                .accessibilityLabel("Choose output directory")
                .accessibilityIdentifier("export.chooseFolder").id("export.chooseFolder")
        }
    }
}
