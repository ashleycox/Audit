import SwiftUI
import UniformTypeIdentifiers

struct MultipleExportView: View {
    @Bindable var options: MultipleExportOptions
    let dismiss: () -> Void

    private enum Page: Equatable {
        case options, review, specification(AudioEncoding), verification
    }
    @State private var page: Page = .options

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch page {
            // Keep navigation within the export window. The same options model supplies the draft,
            // review and verification screens.
            case .options: editor
            case .review: ExportReviewView(options: options)
            case .specification(let format):
                DeliverySpecificationView(format: format, specification: options.deliverySpecifications[format] ?? .init()) {
                    options.saveDeliverySpecification($0, for: format)
                    page = .options
                }.id(format)
            case .verification:
                DeliveryVerificationView(options: options) { report in
                    if options.sourceNavigation?.go(to: report) == true { dismiss() }
                }
            }
            Divider()
            if options.verificationAvailable, page == .options || page == .review {
                Button("Verification Results") { page = .verification }
                    .accessibilityIdentifier("export.delivery.results").padding(.horizontal, 16)
            }
            if page == .options || page == .review || options.job.running {
                ToolResults(job: options.job, offersSharing: true).padding(.horizontal, 16)
            }
            HStack {
                if page == .options || page == .review {
                    Button(page == .review ? "Edit Options" : "Review Outputs") { page = page == .review ? .options : .review }
                        .accessibilityIdentifier("export.reviewOutputs")
                    if (try? options.plan.get().files.count) == 1 {
                        Button("Export One File As…") { options.chooseSingleFile() }
                            .accessibilityIdentifier("export.singleFile").disabled(options.job.running || options.singleFileEncoderIssue != nil)
                    }
                } else {
                    Button("Back to Options") { page = .options }
                        .accessibilityIdentifier("export.delivery.back")
                }
                Spacer()
                Button("Close", action: dismiss).keyboardShortcut(.cancelAction)
                if page == .options || page == .review {
                    Button("Export") { options.start() }
                        .accessibilityIdentifier("export.start")
                        .keyboardShortcut(.defaultAction)
                        .disabled(options.job.running || options.review?.canWrite != true)
                }
            }.padding(.horizontal, 16).padding(.bottom, 12)
        }.frame(minWidth: 520, minHeight: 400)
            .background(Color(nsColor: .windowBackgroundColor))
            .shortcutScope("Export Audio")
            .onChange(of: options.verificationAvailable) {
                if options.verificationAvailable { page = .verification }
            }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if case .timeline = options.source {
                    Picker("Export", selection: $options.scope) {
                        ForEach(options.source.scopes, id: \.self) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("export.scope")
                    if options.scope == .stems {
                        Text("Each selected track includes its gain, positioning and effects, before master processing.").foregroundStyle(.secondary)
                    } else if options.scope == .selectedMix {
                        Text("Mix the audible selected tracks through the master gain and effects.").foregroundStyle(.secondary)
                    }
                }
                ExportRangeFields(options: options)
                HStack(spacing: 12) {
                    Toggle("Verify Exported Files", isOn: $options.verifyExportedFiles)
                        .accessibilityLabel("Verify Exported Files")
                        .accessibilityIdentifier("export.delivery.verify")
                        .helpTag("Decode the written files and check them against their encoder settings and saved requirements.")
                    Button("Delivery Specification…") {
                        if let format = options.highlighted { page = .specification(format) }
                    }
                    .accessibilityIdentifier("export.delivery.editSpecification").disabled(options.highlighted == nil)
                    .helpTag("Set reusable verification requirements for the highlighted format.")
                    Spacer()
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Output formats").font(.headline)
                        List(AudioEncoding.allCases, id: \.self, selection: $options.highlighted) { codec in
                            HStack(spacing: 8) {
                                Toggle("Export " + codec.exportName, isOn: inclusion(codec))
                                    .labelsHidden().accessibilityLabel("Export " + codec.exportName)
                                    .accessibilityIdentifier("export.include." + codec.rawValue)
                                Button(codec.exportName) { options.highlighted = codec }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Edit " + codec.exportName + " settings")
                                    .accessibilityIdentifier("export.edit." + codec.rawValue)
                            }.tag(codec)
                        }
                        .listStyle(.bordered).frame(width: 144, height: 200)
                        .accessibilityLabel("Formats and encoder selection")
                    }
                    if let codec = options.highlighted, let current = options.settings[codec] {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(codec.exportName + " encoder settings").font(.headline)
                            Form {
                                EncoderSettingsFields(settings: Binding(get: { options.settings[codec] ?? current },
                                                                       set: { options.settings[codec] = $0 }))
                            }.formStyle(.columns)
                            ExportDownmixControls(options: options, codec: codec)
                            if ExportCodecPreview.supports(codec) {
                                let items = (try? options.source.items(scope: options.scope, documentName: options.name, interval: options.interval)) ?? []
                                ExportCodecPreviewControls(source: options.source, scope: options.scope, items: items,
                                                           settings: current, playback: options.previewPlayback).id(codec)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                LabeledContent("Output directory") {
                    Text(options.folder?.path(percentEncoded: false) ?? "Choose a folder")
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Button("Choose…") { ToolPanels.folder { options.folder = $0 } }
                        .accessibilityLabel("Choose output directory").accessibilityIdentifier("export.chooseFolder")
                }
                LabeledContent("Name template") {
                    TextField("Name template", text: $options.pattern)
                        .labelsHidden().accessibilityLabel("Name template")
                        .accessibilityIdentifier("export.nameTemplate")
                }
                Text("Use {format}, {project_name}, {track_name}, {track_number}, {marker_name}, {marker_number}, {range_name} or {range_number}. A slash creates a folder. AUdit adds the extension.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Conflicting names", selection: $options.collision) {
                    ForEach(ExportCollision.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("export.conflicts")
                if let review = options.review, review.canWrite {
                    Text("\(review.readyCount) of \(review.rows.count) files to export").foregroundStyle(.secondary)
                } else {
                    Text(options.reviewMessage).foregroundStyle(.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).disabled(options.job.running)
        }
    }

    private func inclusion(_ codec: AudioEncoding) -> Binding<Bool> {
        Binding(get: { options.selected.contains(codec) }, set: { enabled in
            if enabled { options.selected.insert(codec) } else { options.selected.remove(codec) }
        })
    }

}

@MainActor enum MultipleExportWindow {
    static func show(_ source: ExportSource, initial: ExportScope, document: NSDocument?, parent: NSWindow?) {
        guard source.scopes.contains(initial), source.scopes.contains(where: source.canChooseRange(in:)) else { return }
        let name = document?.fileURL?.deletingPathExtension().lastPathComponent ?? document?.displayName ?? "Untitled"
        let preview = ExportPreviewPlayback { [weak document] in
            if let timeline = document?.activeTimeline, timeline.playbackOrigin != nil { timeline.halt() }
            else if let editor = (document as? SoundDocument)?.session, editor.playbackOrigin != nil { editor.halt() }
        }
        let options = MultipleExportOptions(source: source, name: name, initial: initial,
                                            folder: document?.fileURL?.deletingLastPathComponent(),
                                            defaults: document?.activeTimeline?.defaults ?? .standard, previewPlayback: preview,
                                            sourceNavigation: DeliverySourceNavigation(document: document))
        let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 660, height: 600),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        panel.title = "Export Audio"
        panel.isReleasedWhenClosed = false
        panel.contentViewController = ShortcutSurface.hosting(MultipleExportView(options: options) { [weak panel] in
            guard let panel else { return }
            options.close()
            if let owner = panel.sheetParent { owner.endSheet(panel) }
            else { NSApp.stopModal(); panel.orderOut(nil) }
        })
        panel.setContentSize(.init(width: 660, height: 600))
        if let parent { parent.beginSheet(panel) { _ in options.close() } }
        else { NSApp.runModal(for: panel) }
    }
}
