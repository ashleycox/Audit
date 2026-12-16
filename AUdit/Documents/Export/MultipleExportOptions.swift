import AVFAudio
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class MultipleExportOptions {
    let source: ExportSource
    let name: String
    var scope: ExportScope { didSet { updateInputSelection(previous: oldValue == .marked || interval.time == .brackets) } }
    var selected: Set<AudioEncoding> = [.wave] { didSet { refreshReview() } }
    var highlighted: AudioEncoding? = .wave
    var settings: [AudioEncoding: EncoderSettings] { didSet { refreshReview() } }
    var folder: URL? { didSet { savedFolderUnavailable = false; refreshReview() } }
    private static let defaultTemplate = "{format}/{track_name}"
    private var nameTemplate: String
    private var useSingleFileDefault: Bool
    private var enteredName: String?
    var pattern: String {
        get {
            // Respect an explicit path pattern. The factory format folder
            // makes sense only once the user has chosen multiple outputs.
            let single = useSingleFileDefault && hasSingleOutput && nameTemplate == Self.defaultTemplate
            guard let enteredName else { return single ? "{track_name}" : nameTemplate }
            // An explicit folder template in Settings remains in effect when
            // editing just the filename in the compact form.
            let prefix = single ? "" : nameTemplate.lastIndex(of: "/").map { String(nameTemplate[...$0]) } ?? ""
            return prefix + ExportPlan.literal(enteredName)
        }
        set {
            enteredName = nil
            useSingleFileDefault = false
            nameTemplate = newValue
            refreshReview()
        }
    }

    var fileName: String {
        get { enteredName ?? (try? plan.get().files.first?.baseName) ?? ExportPlan.clean(name) }
        set {
            let suffix = selected.first.map { "." + $0.fileExtension } ?? ""
            enteredName = !suffix.isEmpty && newValue.lowercased().hasSuffix(suffix)
                ? String(newValue.dropLast(suffix.count)) : newValue
            refreshReview()
        }
    }

    var hasSingleOutput: Bool {
        !retrying && selected.count == 1 && scope != .stems && (interval.time == .entire || interval.time == .brackets)
    }

    func selectFormat(_ format: AudioEncoding) {
        guard !job.running, !retrying else { return }
        highlighted = format
        selected = [format]
    }
    var interval = ExportInterval() { didSet { updateInputSelection(previous: scope == .marked || oldValue.time == .brackets) } }
    var metadata = ExportMetadataPolicy() { didSet { refreshReview() } }
    var answers: [ExportMetadataPolicy.Field: Bool] = [:] { didSet { refreshReview() } }
    var collision: ExportCollision = .number { didSet { refreshReview() } }
    let job = ToolWork()
    let previewPlayback: ExportPreviewPlayback
    let sourceNavigation: DeliverySourceNavigation?
    let cueBoundaries: [ExportSource.Boundary]
    private var applyingSetup = false
    private var failedFiles = Set<ExportPlan.OutputID>()
    private var protectedFiles = Set<ExportPlan.PublishedFile>()
    private(set) var retrying = false
    // A retry belongs to a specific export. Never apply the failed-file
    // selection from a later job to an earlier Activity row.
    @ObservationIgnored private var lastExport: UUID?
    @ObservationIgnored weak var panel: NSWindow?
    private(set) var activityReview: UUID?
    var canRetry: Bool { !failedFiles.isEmpty && !job.running }

    var outputCount: String {
        let count = (try? plan.get().files.count) ?? 0
        guard let review else { return count == 1 ? "1 planned file" : "\(count) planned files" }
        if review.completed {
            let written = review.rows.filter { $0.outcome?.output.skipped == false }.count
            return written == 1 ? "1 file written" : "\(written) files written"
        }
        guard review.canWrite else { return "0 files ready" }
        return review.readyCount == 1 ? "1 file to write" : "\(review.readyCount) files to write"
    }

    func included(_ codec: AudioEncoding) -> Bool {
        retrying ? failedFiles.contains { $0.encoding == codec } : selected.contains(codec)
    }

    func reviewFailedOutputs() {
        guard canRetry else { return }
        retrying = true
        refreshReview()
    }

    func allOutputs() {
        guard !job.running else { return }
        retrying = false
        failedFiles = []
        protectedFiles = []
        clearVerification()
        refreshReview()
    }
    private var verificationChoice: ExportSetup.Verification?
    var setupVerification: ExportSetup.Verification { verificationChoice ?? .automatic }
    var verifyExportedFiles: Bool {
        get {
            switch verificationChoice {
            case .always: true
            case .automatic: selected.contains { deliverySpecifications[$0]?.hasTarget == true }
            case .never, nil: false
            }
        }
        set { verificationChoice = newValue ? .always : .never }
    }
    private(set) var deliverySpecifications: [AudioEncoding: DeliverySpecification]
    private(set) var verificationResults: [DeliveryVerification.Report] = []
    private(set) var verificationAvailable = false
    private(set) var verificationMessage = ""
    private(set) var review: ExportReview?
    private(set) var reviewMessage = ""
    private(set) var savedFolderUnavailable = false
    @ObservationIgnored private(set) var reviewTask: Task<Void, Never>?
    @ObservationIgnored private var folderTask: Task<Void, Never>?
    @ObservationIgnored private var voice: AVSpeechSynthesizer?
    private let announcement: (@MainActor (String) -> Void)?
    let defaults: UserDefaults

    init(source: ExportSource, name: String, initial: ExportScope, folder: URL?, defaults: UserDefaults = .standard,
         initialInterval: ExportInterval? = nil, singleFile: Bool = false,
         previewPlayback: ExportPreviewPlayback = ExportPreviewPlayback(),
         sourceNavigation: DeliverySourceNavigation? = nil,
         announce: (@MainActor (String) -> Void)? = nil) {
        self.source = source
        self.name = name
        self.previewPlayback = previewPlayback
        self.sourceNavigation = sourceNavigation
        self.defaults = defaults
        announcement = announce
        scope = initial == .marked ? .sound : initial
        cueBoundaries = source.cueBoundaries
        useSingleFileDefault = singleFile
        nameTemplate = defaults.string(forKey: "exportPathPattern") ?? Self.defaultTemplate
        if initialInterval?.time == .namedRanges { nameTemplate = "{format}/{range_name}" }
        let bookmark = defaults.data(forKey: "exportOutputFolder")
        self.folder = bookmark == nil ? folder : nil
        settings = Dictionary(uniqueKeysWithValues: AudioEncoding.allCases.map { ($0, .defaults(for: $0, in: defaults)) })
        deliverySpecifications = Dictionary(uniqueKeysWithValues: AudioEncoding.allCases.map { ($0, .saved(for: $0, in: defaults)) })
        job.document = sourceNavigation?.document
        job.title = "Export Audio"
        job.category = .export
        if let initialInterval { interval = initialInterval }
        else if initial == .marked { interval = ExportInterval(time: .brackets) }
        if let bookmark {
            reviewMessage = "Locating the saved output directory…"
            folderTask = Task { [weak self] in
                do {
                    let resolved = try await Self.resolveFolder(bookmark)
                    guard !Task.isCancelled, self?.folder == nil else { return }
                    self?.folder = resolved
                } catch {
                    guard !Task.isCancelled, self?.folder == nil else { return }
                    self?.savedFolderUnavailable = true
                    self?.refreshReview()
                }
            }
        } else { refreshReview() }
    }

    @concurrent private static func resolveFolder(_ data: Data) async throws -> URL {
        _ = try await WorkingFolders.displayPath(for: data)
        return try WorkingFolders.resolve(data)
    }

    // A refresh can replace the review task while an earlier task is finishing. Wait for the latest
    // result used by the current options.
    func waitForReview() async {
        await folderTask?.value
        await reviewTask?.value
    }

    private(set) var plan: Result<ExportPlan, Error> = .failure(ToolFailure.problem("Choose the export source."))

    private func makePlan() -> Result<ExportPlan, Error> {
        Result {
            if let enteredName {
                guard !enteredName.contains("/") else {
                    throw ToolFailure.problem("Remove the slash from the file name. Use Name template in Advanced Options to create folders.")
                }
                guard !enteredName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ToolFailure.problem("Enter a file name.")
                }
            }
            let candidate = try ExportPlan(source: source, scope: scope, documentName: name, pattern: pattern,
                           settings: AudioEncoding.allCases.filter(selected.contains).compactMap { settings[$0] }, interval: interval,
                           metadata: metadata, answers: answers)
            return retrying ? try candidate.retrying(failedFiles, protecting: protectedFiles) : candidate
        }
    }

    /// Validate against this project before mutating the draft. The folder
    /// and specifications stay local, even if the setup came from another Mac.
    func apply(_ setup: ExportSetup) throws {
        guard !job.running else { throw ToolFailure.problem("Wait for the current export to finish.") }
        let range = try setup.interval(in: source)
        let candidate = try ExportPlan(source: source, scope: setup.scope, documentName: name, pattern: setup.pattern,
                                       settings: setup.formats, interval: range, metadata: setup.metadata ?? .init())
        previewPlayback.stop()
        applyingSetup = true
        retrying = false
        failedFiles = []
        protectedFiles = []
        clearVerification()
        scope = setup.scope
        interval = range
        selected = Set(setup.formats.map(\.encoding))
        for format in setup.formats { settings[format.encoding] = format }
        highlighted = setup.formats.first?.encoding
        pattern = setup.pattern
        collision = setup.collision
        metadata = setup.metadata ?? .init()
        answers = [:]
        verificationChoice = setup.verification
        applyingSetup = false
        refreshReview(prepared: candidate)
    }

    private func updateInputSelection(previous: Bool) {
        guard !applyingSetup else { return }
        // A different range or scope can reuse item indices for completely
        // different sources. Such a change starts a new export.
        failedFiles = []
        protectedFiles = []
        retrying = false
        let marked = scope == .marked || interval.time == .brackets
        if case .waveform(let audio, _, let channels) = source, previous != marked,
           channels != Array(0..<audio.channelCount), settings.values.contains(where: { $0.stereoRouting != nil }) {
            settings = settings.mapValues { original in
                var revised = original
                revised.stereoRouting = nil
                return revised
            }
        } else { refreshReview() }
    }

    // Plan and inspect a specific snapshot of the options. A later refresh can supersede the result
    // before the asynchronous inspection completes.
    func refreshReview(prepared: ExportPlan? = nil) {
        guard !applyingSetup else { return }
        reviewTask?.cancel()
        review = nil
        plan = prepared.map { .success($0) } ?? makePlan()
        switch plan {
        case .failure(let error): reviewMessage = error.localizedDescription
        case .success(let plan):
            guard let folder else {
                reviewMessage = savedFolderUnavailable ? "The saved output directory is unavailable. Choose a folder to continue." : "Choose an output directory."
                return
            }
            reviewMessage = "Checking the output directory…"
            let policy = collision
            reviewTask = Task { [weak self] in
                do {
                    let reviewed = try await ExportReview.inspect(plan, folder: folder, collision: policy)
                    guard !Task.isCancelled else { return }
                    self?.review = reviewed
                    let prefix = self?.retrying == true ? "Failed outputs only. " : ""
                    self?.reviewMessage = prefix + reviewed.summary(for: plan)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.reviewMessage = error.localizedDescription
                }
            }
        }
    }

    func readSummary() {
        var text = reviewMessage
        if let review, case .success(let plan) = plan {
            var stated = Set<String>()
            let settings = review.rows.compactMap { row -> String? in
                let details = plan.settingsDescription(for: row.file)
                return stated.insert(details).inserted ? details : nil
            }
            text += ". " + settings.joined(separator: ". ")
        }
        if let announcement { announcement(text) }
        else if NSWorkspace.shared.isVoiceOverEnabled { EditorSpeech().speak(text) }
        else {
            let speaker = voice ?? AVSpeechSynthesizer()
            voice = speaker
            speaker.stopSpeaking(at: .immediate)
            speaker.speak(AVSpeechUtterance(string: text))
        }
    }

    func close() {
        lastExport = nil
        previewPlayback.stop()
        reviewTask?.cancel()
        folderTask?.cancel()
        voice?.stopSpeaking(at: .immediate)
        job.cancel()
    }

    var singleFileEncoderIssue: String? {
        guard case .success(let plan) = plan, plan.files.count == 1, let file = plan.files.first else { return nil }
        return plan.encoderIssue(for: file)
    }

    func saveDeliverySpecification(_ specification: DeliverySpecification, for format: AudioEncoding) {
        guard specification.isValid, !job.running else { return }
        specification.save(for: format, in: defaults)
        deliverySpecifications[format] = specification
    }

    /// Keep destination selection attached to the export that requested it.
    /// A detached save panel could otherwise outlive its originating session.
    private func present(_ chooser: NSSavePanel, completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        guard let panel else { chooser.begin(completionHandler: completion); return }
        guard panel.attachedSheet == nil else { return }
        let previous = panel.firstResponder
        chooser.beginSheetModal(for: panel) { [weak panel, weak previous] response in
            completion(response)
            guard let panel, let previous, (previous as? NSView)?.window === panel else { return }
            panel.makeFirstResponder(previous)
        }
    }

    func chooseFolder() {
        guard !job.running else { return }
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.directoryURL = folder
        chooser.prompt = "Choose"
        present(chooser) { [weak self] result in
            if result == .OK, let url = chooser.url { self?.folder = url }
        }
    }

    func chooseSingleFile() {
        guard !job.running, !retrying, singleFileEncoderIssue == nil, case .success(let plan) = plan, plan.files.count == 1, let file = plan.files.first else { return }
        previewPlayback.stop()
        let panel = NSSavePanel()
        panel.prompt = "Export"
        panel.directoryURL = review?.rows.first?.url.deletingLastPathComponent() ?? folder
        panel.nameFieldStringValue = review?.rows.first?.url.lastPathComponent ?? file.components.last ?? name
        panel.allowedContentTypes = [UTType(filenameExtension: file.settings.encoding.fileExtension) ?? .data]
        panel.isExtensionHidden = false
        let specifications = verifyExportedFiles ? deliverySpecifications : nil
        present(panel) { [self] response in
            guard response == .OK, let url = panel.url, !self.job.running else { return }
            let id = UUID()
            self.lastExport = id
            self.clearVerification()
            self.job.run(count: 1, defaults: self.defaults, destination: url,
                         recovery: "Choose the destination again. Check the existing file before replacing it.",
                         retryTitle: "Choose Destination…", retry: { [weak owner = self] in
                guard let self = owner, self.lastExport == id, !self.job.running, !self.retrying, self.singleFileEncoderIssue == nil,
                      case .success(let current) = self.plan, current.files.count == 1 else { return false }
                self.panel?.makeKeyAndOrderFront(nil)
                self.chooseSingleFile()
                return true
            }) { work in
                defer { self.endExport() }
                work.activity = url.lastPathComponent
                let output = try await ExportWriter.writeSingle(plan, to: url)
                work.completed = 1
                work.outputs = [.init(text: url.path(percentEncoded: false), file: url)]
                if let specifications {
                    await self.verify([output], accessURL: url, specifications: specifications, work: work)
                }
            }
        }
    }

    func start(approved: [ExportReview.Replacement] = []) {
        guard !job.running, let folder, let review, review.canWrite, approved == review.replacements, case .success(let plan) = plan else { return }
        previewPlayback.stop()
        clearVerification()
        let id = UUID()
        lastExport = id
        let policy = collision
        let specifications = verifyExportedFiles ? deliverySpecifications : nil
        job.run(count: plan.files.count, defaults: defaults, destination: folder,
                recovery: "Review the failed outputs or check the destination again. Confirm any replacements in Export Audio.",
                retryTitle: "Review Export", retry: { [weak self] in
            guard let self, self.lastExport == id, !self.job.running, self.panel?.attachedSheet == nil else { return false }
            if self.canRetry { self.reviewFailedOutputs() }
            else { self.refreshReview() }
            self.activityReview = id
            self.panel?.makeKeyAndOrderFront(nil)
            return true
        }) { work in
            defer {
                // Archive the actual publication decisions for review. A
                // failed transaction still needs a new directory inspection.
                if self.review?.completed != true { self.endExport() }
            }
            let outputs = try await ExportWriter.writeReviewed(plan, to: folder, collision: policy, expected: review.directoryID, approved: approved) { index, path in
                work.completed = index
                work.activity = path
            }
            work.completed = outputs.count
            work.outputs = outputs.map { output in
                let path = output.url.path(percentEncoded: false)
                return .init(text: output.skipped ? "Skipped · " + path : path, file: output.skipped ? nil : output.url)
            }
            if let specifications {
                await self.verify(outputs, accessURL: folder, specifications: specifications, work: work)
            }
            let published = review.published(outputs, specifications: specifications, reports: self.verificationResults)
            self.review = published
            self.reviewMessage = published.summary(for: plan)
            if !self.retrying { self.protectedFiles = [] }
            self.failedFiles = []
            for row in published.rows {
                guard let outcome = row.outcome else { continue }
                if outcome.failed {
                    self.failedFiles.insert(row.file.outputID)
                } else if let identity = outcome.identity {
                    self.protectedFiles.insert(identity)
                }
            }
            if !self.failedFiles.isEmpty { work.needsReview(self.reviewMessage) }
            self.retrying = false
            self.applyingSetup = true
            self.answers = [:]
            self.applyingSetup = false
        }
    }

    private func endExport() {
        if answers.isEmpty { refreshReview() }
        else { answers = [:] }
    }

    private func clearVerification() {
        verificationAvailable = false
        verificationResults = []
        verificationMessage = ""
        previewPlayback.resetDelivery()
    }

    // Verify the URLs actually published by the writer, with their recorded expectations, because
    // collision handling may change final names.
    private func verify(_ outputs: [ExportWriter.Output], accessURL: URL,
                        specifications: [AudioEncoding: DeliverySpecification], work: ToolWork) async {
        let written = outputs.compactMap { output in output.verification.map { (output.url, $0) } }
        guard !written.isEmpty else { return }
        verificationMessage = "Checking the exported files…"
        verificationAvailable = true
        work.total += written.count
        do {
            for (url, expectation) in written {
                try Task.checkCancellation()
                work.activity = "Verifying " + url.lastPathComponent
                let specification = specifications[expectation.encoding] ?? .init()
                let report = try await DeliveryVerification.inspect(url, accessURL: accessURL, expectation: expectation,
                                                                    specification: specification)
                verificationResults.append(report)
                work.completed += 1
            }
            let reviewed = verificationResults.filter { !$0.findings.isEmpty }.count
            if written.count == 1 {
                verificationMessage = reviewed == 0 ? "The file passed the checks." : "The exported file needs review."
            } else {
                verificationMessage = reviewed == 0 ? "All exported files passed the checks."
                    : "\(reviewed.formatted()) of \(written.count.formatted()) exported files need review."
            }
            if reviewed > 0 { work.needsReview(verificationMessage) }
        } catch {
            let checked = verificationResults.count
            verificationMessage = "Verification stopped after \(checked.formatted()) of \(written.count.formatted()) files. The exported files are still available."
            work.needsReview(verificationMessage)
        }
    }
}
