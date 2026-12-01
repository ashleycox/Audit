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
    var pattern: String { didSet { refreshReview() } }
    var interval = ExportInterval() { didSet { updateInputSelection(previous: scope == .marked || oldValue.time == .brackets) } }
    var collision: ExportCollision = .number { didSet { refreshReview() } }
    let job = ToolWork()
    let previewPlayback: ExportPreviewPlayback
    let sourceNavigation: DeliverySourceNavigation?
    let cueBoundaries: [ExportSource.Boundary]
    var verifyExportedFiles = false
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
    private let defaults: UserDefaults

    init(source: ExportSource, name: String, initial: ExportScope, folder: URL?, defaults: UserDefaults = .standard,
         initialInterval: ExportInterval? = nil,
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
        pattern = defaults.string(forKey: "exportPathPattern") ?? "{format}/{track_name}"
        if initialInterval?.time == .namedRanges { pattern = "{format}/{range_name}" }
        let bookmark = defaults.data(forKey: "exportOutputFolder")
        self.folder = bookmark == nil ? folder : nil
        settings = Dictionary(uniqueKeysWithValues: AudioEncoding.allCases.map { ($0, .defaults(for: $0, in: defaults)) })
        deliverySpecifications = Dictionary(uniqueKeysWithValues: AudioEncoding.allCases.map { ($0, .saved(for: $0, in: defaults)) })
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
        let url = try WorkingFolders.resolve(data)
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw CocoaError(.fileNoSuchFile) }
        return url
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
            try ExportPlan(source: source, scope: scope, documentName: name, pattern: pattern,
                           settings: AudioEncoding.allCases.filter(selected.contains).compactMap { settings[$0] }, interval: interval)
        }
    }

    private func updateInputSelection(previous: Bool) {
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
    func refreshReview() {
        reviewTask?.cancel()
        review = nil
        plan = makePlan()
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
                    self?.reviewMessage = reviewed.summary(for: plan)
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

    func chooseSingleFile() {
        guard !job.running, singleFileEncoderIssue == nil, case .success(let plan) = plan, plan.files.count == 1, let file = plan.files.first else { return }
        previewPlayback.stop()
        let panel = NSSavePanel()
        panel.prompt = "Export"
        panel.directoryURL = review?.rows.first?.url.deletingLastPathComponent() ?? folder
        panel.nameFieldStringValue = review?.rows.first?.url.lastPathComponent ?? file.components.last ?? name
        panel.allowedContentTypes = [UTType(filenameExtension: file.settings.encoding.fileExtension) ?? .data]
        panel.isExtensionHidden = false
        let specifications = verifyExportedFiles ? deliverySpecifications : nil
        panel.begin { response in
            guard response == .OK, let url = panel.url, !self.job.running else { return }
            self.clearVerification()
            self.job.run(count: 1) { work in
                defer { self.refreshReview() }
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

    func start() {
        guard !job.running, let folder, let review, review.canWrite, case .success(let plan) = plan else { return }
        previewPlayback.stop()
        clearVerification()
        let policy = collision
        let specifications = verifyExportedFiles ? deliverySpecifications : nil
        job.run(count: plan.files.count) { work in
            defer { self.refreshReview() }
            let outputs = try await ExportWriter.writeReviewed(plan, to: folder, collision: policy, expected: review.directoryID) { index, path in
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
        }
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
            verificationMessage = reviewed == 0 ? "All exported files passed the checks."
                : "\(reviewed.formatted()) of \(written.count.formatted()) exported files need review."
        } catch {
            let checked = verificationResults.count
            verificationMessage = "Verification stopped after \(checked.formatted()) of \(written.count.formatted()) files. The exported files are still available."
        }
    }
}
