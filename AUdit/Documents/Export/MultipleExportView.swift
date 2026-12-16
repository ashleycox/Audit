import SwiftUI
import UniformTypeIdentifiers

struct MultipleExportView: View {
    @Bindable var options: MultipleExportOptions
    let dismiss: () -> Void

    @State private var advanced: Bool

    init(options: MultipleExportOptions, expanded: Bool? = nil, dismiss: @escaping () -> Void) {
        self.options = options
        self.dismiss = dismiss
        _advanced = State(initialValue: expanded ?? (!options.hasSingleOutput || options.highlighted != options.selected.first))
    }

    private enum Page: Equatable {
        case options, setups, metadata, review, specification(AudioEncoding), verification, replace([ExportReview.Replacement])
    }
    @State private var page: Page = .options
    @State private var correction: ExportCorrection?
    @State private var chapterDraft: AudioSequence?

    private func edit(_ format: AudioEncoding, target: ExportCorrection) {
        guard !options.job.running else { return }
        // Keep the scope narrow when following a verification failure.
        if options.canRetry && !options.retrying { options.reviewFailedOutputs() }
        advanced = true
        options.highlighted = format
        correction = target
        switch target {
        case .metadata: page = .metadata
        case .peak, .loudness: page = .specification(format)
        case .rate where format == .opus: correction = .format; page = .options
        default: page = .options
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch page {
            // Keep navigation within the export window. The same options model supplies the draft,
            // review and verification screens.
            case .options:
                GeometryReader { bounds in
                    ScrollViewReader { proxy in
                        editor(stacked: bounds.size.width < 610)
                            .environment(\.exportCorrection, correction)
                            .onAppear { if let correction { proxy.scrollTo(correction.field, anchor: .center) } }
                            .onDisappear { correction = nil }
                    }
                }
            case .metadata: ExportMetadataView(options: options)
            case .setups:
                Form {
                    Section("Saved choices") {
                        ExportSetupView(options: options) { page = .options }
                    }
                }.formStyle(.grouped).defaultAppStorage(options.defaults)
            case .replace(let replacements):
                VStack(alignment: .leading, spacing: 10) {
                    Text("Replace existing files?").font(.headline)
                    Text("These files in the output directory will be replaced. This cannot be undone.")
                    Text(options.folder?.path(percentEncoded: false) ?? "").textSelection(.enabled)
                    List(replacements, id: \.path) { Text($0.path).textSelection(.enabled) }
                        .accessibilityLabel("Files to replace")
                }.padding(16)
            case .review: ExportReviewView(options: options, correct: edit)
            case .specification(let format):
                DeliverySpecificationView(format: format, specification: options.deliverySpecifications[format] ?? .init(),
                                          correction: correction) {
                    options.saveDeliverySpecification($0, for: format)
                    correction = nil
                    page = .options
                }.id(format)
            case .verification:
                DeliveryVerificationView(options: options, correct: edit) { report in
                    if options.sourceNavigation?.go(to: report) == true { dismiss() }
                }
            }
            Divider()
            if page == .options || page == .review || page == .verification {
                HStack {
                    if options.verificationAvailable && page != .verification {
                        Button("Verification Results") { page = .verification }
                            .accessibilityIdentifier("export.delivery.results")
                    } else if page == .verification && options.review?.completed == true {
                        Button("Review Outputs") { page = .review }.accessibilityIdentifier("export.reviewOutputs")
                    }
                    if options.retrying {
                        Text("Failed outputs only").font(.callout)
                        Button("All Outputs") { options.allOutputs() }.accessibilityIdentifier("export.delivery.all")
                    } else if options.canRetry {
                        Button("Review Failed Only") { options.reviewFailedOutputs(); page = .review }
                            .accessibilityIdentifier("export.delivery.failed")
                    }
                }.controlSize(.small).padding(.horizontal, 16).disabled(options.job.running)
            }
            if page == .options || options.job.running {
                ToolResults(job: options.job, offersSharing: true).padding(.horizontal, 16)
            }
            HStack {
                if page == .options || page == .review {
                    Button(page == .review ? "Edit Options" : "Review Outputs") { page = page == .review ? .options : .review }
                        .accessibilityIdentifier("export.reviewOutputs")
                    if (advanced || page == .review), !options.retrying, (try? options.plan.get().files.count) == 1 {
                        Button("Export One File As…") { options.chooseSingleFile() }
                            .accessibilityIdentifier("export.singleFile").disabled(options.job.running || options.singleFileEncoderIssue != nil)
                    }
                } else if case .replace(let replacements) = page {
                    Button("Cancel") { page = .review }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("export.delivery.cancelReplace")
                    Spacer()
                    Button("Replace Files", role: .destructive) {
                        page = .review
                        options.start(approved: replacements)
                    }.accessibilityIdentifier("export.delivery.confirmReplace")
                        .disabled(options.review?.replacements != replacements || options.job.running)
                } else {
                    Button("Back to Options") { page = .options }
                        .accessibilityIdentifier("export.delivery.back")
                }
                Spacer()
                if case .replace = page { EmptyView() }
                else { Button("Close", action: dismiss).keyboardShortcut(.cancelAction) }
                if page == .options || page == .review {
                    Button(options.retrying ? "Retry Failed" : "Export") {
                        if let review = options.review, !review.replacements.isEmpty { page = .replace(review.replacements) }
                        else { options.start() }
                    }
                        .accessibilityIdentifier("export.start")
                        .keyboardShortcut(.defaultAction)
                        .disabled(options.job.running || options.review?.canWrite != true)
                }
            }.padding(.horizontal, 16).padding(.bottom, 12)
        }.frame(minWidth: 520, minHeight: 320)
            .background(Color(nsColor: .windowBackgroundColor))
            .shortcutScope("Export Audio")
            .sheet(item: $chapterDraft) { draft in SequenceEditor(draft: draft, job: options.job) }
            .onChange(of: advanced || page != .options) { _, showMore in
                MultipleExportWindow.sizes.resize(options.panel, expanded: showMore)
                options.panel?.contentMinSize = .init(width: 520, height: showMore ? 400 : 320)
            }
            .onChange(of: options.activityReview) { page = .review }
            .onChange(of: options.verificationAvailable) {
                if options.verificationAvailable { page = .verification }
            }
    }

    private func editor(stacked: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !advanced { ExportBasicFields(options: options) }
                Button {
                    advanced.toggle()
                } label: {
                    Label("Advanced Options", systemImage: advanced ? "chevron.down" : "chevron.right")
                        .fontWeight(.medium)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("export.advanced")
                .accessibilityValue(advanced ? "Expanded" : "Collapsed")
                .revealShortcuts(foldedShortcuts, whenExpanded: $advanced)
                if advanced { advancedFields(stacked: stacked) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).disabled(options.job.running)
        }
    }

    @ViewBuilder private func advancedFields(stacked: Bool) -> some View {
        HStack {
            Button("Export Setups…") { page = .setups }
                .accessibilityIdentifier("export.delivery.setups")
            Button("Metadata Rules…") { page = .metadata }
                .accessibilityIdentifier("export.delivery.metadata")
            Spacer()
            Text(options.outputCount)
                .font(.callout).foregroundStyle(.secondary)
        }
        if case .timeline = options.source {
            Picker("Tracks", selection: $options.scope) {
                ForEach(options.source.scopes, id: \.self) { Text($0.title).tag($0) }
            }.accessibilityIdentifier("export.scope").disabled(options.retrying)
            if options.scope == .stems {
                Text("Each selected track includes its gain, positioning and effects, before master processing.").foregroundStyle(.secondary)
            } else if options.scope == .selectedMix {
                Text("Mix the audible selected tracks through the master gain and effects.").foregroundStyle(.secondary)
            }
        }
        ExportRangeFields(options: options).id("export.timeRange").disabled(options.retrying)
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
        // At sheet widths the encoder's widest fields need the full row.
        // AnyLayout preserves focus and preview state during live resizing.
        let formatLayout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                   : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        formatLayout {
            VStack(alignment: .leading, spacing: 4) {
                Text("Output formats").font(.headline).id("export.formats")
                List(AudioEncoding.allCases, id: \.self, selection: $options.highlighted) { codec in
                    HStack(spacing: 8) {
                        Toggle("Export " + codec.exportName, isOn: inclusion(codec))
                            .labelsHidden().accessibilityLabel("Export " + codec.exportName)
                            .accessibilityIdentifier("export.include." + codec.rawValue).disabled(options.retrying)
                        Button(codec.exportName) { options.highlighted = codec }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit " + codec.exportName + " settings")
                            .accessibilityIdentifier("export.edit." + codec.rawValue)
                    }.tag(codec)
                }
                .listStyle(.bordered).frame(width: stacked ? nil : 144, height: 200)
                .accessibilityLabel("Formats and encoder selection")
            }
            if let codec = options.highlighted, let current = options.settings[codec] {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Editing " + codec.exportName + (options.included(codec) ? " · checked" : " · not included"))
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                    Form {
                        EncoderSettingsFields(settings: Binding(get: { options.settings[codec] ?? current },
                                                               set: { options.settings[codec] = $0 }))
                    }.formStyle(.columns)
                    ExportDownmixControls(options: options, codec: codec)
                    if codec.chapterScale != nil, current.includeCues, !options.retrying {
                        Button("Review Chapters…") { prepareChapters(codec) }
                            .accessibilityIdentifier("sequence.chapters")
                            .disabled(chapterSettings(codec) == nil)
                            .helpTag("Choose one source or interval with markers to arrange a separate chaptered file.")
                    }
                    if ExportCodecPreview.supports(codec) {
                        let items = (try? options.source.items(scope: options.scope, documentName: options.name, interval: options.interval)) ?? []
                        ExportCodecPreviewControls(source: options.source, scope: options.scope, items: items,
                                                   settings: current, playback: options.previewPlayback).id(codec)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        ExportLocationField(options: options)
        LabeledContent("Name template") {
            TextField("Name template", text: $options.pattern)
                .labelsHidden().accessibilityLabel("Name template")
                .shortcutField("export.nameTemplate")
        }
        Text("Use {format}, {project_name}, {track_name}, {track_number}, {marker_name}, {marker_number}, {range_name} or {range_number}. A slash creates a folder. AUdit adds the extension.")
            .font(.callout).foregroundStyle(.secondary)
        Picker("Conflicting names", selection: $options.collision) {
            ForEach(ExportCollision.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("export.conflicts").id("export.conflicts")
        if options.review?.canWrite != true {
            Text(options.reviewMessage).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var foldedShortcuts: [ShortcutTarget] {
        let chapters = options.highlighted.flatMap { chapterSettings($0) }
        return DeliveryVerificationShortcuts.folded(in: options, chapters: !options.retrying && chapters != nil)
    }

    private func chapterSettings(_ codec: AudioEncoding) -> EncoderSettings? {
        guard codec.chapterScale != nil, options.settings[codec]?.includeCues == true,
              case .success(let plan) = options.plan, plan.items.count == 1, options.selected.contains(codec),
              let resolution = plan.metadata[codec], resolution.settings.includeCues, resolution.issue == nil else { return nil }
        let item = plan.items[0]
        let range = item.range ?? (plan.scope == .marked ? plan.source.brackets : 0..<plan.source.duration)
        switch plan.source {
        case .waveform(let clip, _, _):
            guard clip.cuePoints.contains(where: { range.contains($0.frame) }) else { return nil }
        case .timeline(let project, let ids, _):
            guard let mix = try? plan.source.scopedMix(project, ids: ids, scope: plan.scope, item: item),
                  mix.mixCues.contains(where: { range.contains($0.frame) }) else { return nil }
        }
        return resolution.settings
    }

    private func prepareChapters(_ codec: AudioEncoding) {
        guard case .success(let plan) = options.plan, let item = plan.items.first,
              let format = chapterSettings(codec), !options.job.running else { return }
        options.previewPlayback.stop()
        options.job.run(count: 1, defaults: options.defaults) { work in
            work.activity = "Reading chapter positions"
            let unavailable = try await ExportWriter.unavailablePlugins(in: plan.source, scope: plan.scope)
            let audio = try await plan.source.render(item, scope: plan.scope, unavailable: unavailable)
            try Task.checkCancellation()
            guard !audio.cuePoints.isEmpty else { throw ToolFailure.problem("Add markers to this passage before reviewing chapters.") }
            chapterDraft = AudioSequence(clip: audio, cues: audio.cueFrames, name: item.name, use: .chapters, settings: format)
        }
    }

    private func inclusion(_ codec: AudioEncoding) -> Binding<Bool> {
        Binding(get: { options.included(codec) }, set: { enabled in
            if enabled { options.selected.insert(codec) } else { options.selected.remove(codec) }
        })
    }

}

@MainActor enum MultipleExportWindow {
    static let sizes = SheetDimensions(compact: .init(width: 540, height: 334), expanded: .init(width: 660, height: 600))

    /// Run Command must resolve the same document and selection as File → Export Audio.
    /// Never redirect to the current key window after choosing a setup.
    private static func destination(in window: NSWindow?) -> (NSDocument, ExportSource, ExportScope)? {
        guard let window, window.attachedSheet == nil,
              let document = window.windowController?.document as? NSDocument,
              (document as? SoundDocument)?.savingAudio != true else { return nil }
        if let timeline = document.activeTimeline {
            guard timeline.canPerform(.exportSound) else { return nil }
            return (document, .timeline(timeline.project, timeline.selectedTracks, selection: timeline.selection), .project)
        }
        guard let editor = (document as? SoundDocument)?.session, editor.canPerform(.exportSound) else { return nil }
        return (document, .waveform(editor.clip, editor.selection, editor.selectedChannels), .sound)
    }

    private static func baseName(_ document: NSDocument?) -> String {
        document?.fileURL?.deletingPathExtension().lastPathComponent ?? document?.displayName ?? "Untitled"
    }

    static func canShow(in window: NSWindow?, format: AudioEncoding? = nil, setup: ExportSetup? = nil) -> Bool {
        guard let (document, source, _) = destination(in: window) else { return false }
        guard let setup else { return true }
        guard format == nil, let range = try? setup.interval(in: source) else { return false }
        return (try? ExportPlan(source: source, scope: setup.scope, documentName: baseName(document),
                                pattern: setup.pattern, settings: setup.formats, interval: range,
                                metadata: setup.metadata ?? .init())) != nil
    }

    @discardableResult static func show(in window: NSWindow?, format: AudioEncoding? = nil, setup: ExportSetup? = nil) -> Bool {
        guard let (document, source, scope) = destination(in: window) else { return false }
        return show(source, initial: scope, document: document, parent: window, format: format, setup: setup)
    }

    @discardableResult static func show(_ source: ExportSource, initial: ExportScope, document: NSDocument?,
                                        parent: NSWindow?, format: AudioEncoding? = nil, setup: ExportSetup? = nil) -> Bool {
        guard source.scopes.contains(initial), source.scopes.contains(where: source.canChooseRange(in:)),
              parent?.attachedSheet == nil, setup == nil || format == nil else { return false }
        let name = baseName(document)
        let preview = ExportPreviewPlayback { [weak document] in
            if let timeline = document?.activeTimeline, timeline.playbackOrigin != nil { timeline.halt() }
            else if let editor = (document as? SoundDocument)?.session, editor.playbackOrigin != nil { editor.halt() }
        }
        let options = MultipleExportOptions(source: source, name: name, initial: initial,
                                            folder: document?.fileURL?.deletingLastPathComponent(),
                                            defaults: document?.activeTimeline?.defaults ?? (document as? SoundDocument)?.session?.defaults ?? .standard,
                                            singleFile: setup == nil && initial != .stems,
                                            previewPlayback: preview,
                                            sourceNavigation: DeliverySourceNavigation(document: document))
        if let setup {
            do { try options.apply(setup) }
            catch { options.close(); return false }
        } else if let format {
            options.selectFormat(format)
        }
        let expanded = setup != nil || !options.hasSingleOutput
        let size = expanded ? sizes.expanded : sizes.compact
        let panel = NSPanel(contentRect: .init(origin: .zero, size: size),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        options.panel = panel
        panel.title = "Export Audio"
        panel.isReleasedWhenClosed = false
        panel.contentViewController = ShortcutSurface.hosting(MultipleExportView(options: options, expanded: expanded) { [weak panel] in
            guard let panel else { return }
            options.close()
            if let owner = panel.sheetParent { owner.endSheet(panel) }
            else { NSApp.stopModal(); panel.orderOut(nil) }
        }, sizing: [])
        panel.contentMinSize = .init(width: 520, height: expanded ? 400 : 320)
        panel.setContentSize(size)
        if let parent {
            let previous = parent.firstResponder
            parent.beginSheet(panel) { [weak parent, weak previous] _ in
                options.close()
                guard let parent, let previous, (previous as? NSView)?.window === parent else { return }
                parent.makeFirstResponder(previous)
            }
        } else { NSApp.runModal(for: panel) }
        return true
    }
}
