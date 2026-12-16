import AppKit
import Observation

@MainActor @Observable final class BatchSplitSetup {
    enum Mode { case count, duration, cues }

    struct Result: Identifiable {
        var id: URL { file }
        let file: URL
        let folder: URL?
        let details: String
    }

    struct CutAdjustment: Identifiable {
        var id: Int { number }
        let file: URL
        let number: Int
        let frame: Int
        let allowedFrames: ClosedRange<Int>
        let sampleRate: Double
    }

    let job: ToolWork
    var inputs: [URL] = []
    var selectedInput: URL?
    var includeSubfolders = false
    var mode = Mode.count
    var count = 30.formatted(.number.grouping(.never))
    var duration = 60.formatted(.number.grouping(.never))
    var snapToSilence = false
    var detection: DetectionOptions
    var searchSeconds = 2.formatted(.number.grouping(.never))
    var naming = BatchSplit.Naming()
    var trashOriginals = false
    var showingResults = false
    private(set) var showingPreview = false
    private(set) var preview: BatchSplit.Preview?
    private(set) var previewOptions: BatchSplitPreset.Options?
    var selectedPreviewFile: URL? {
        didSet {
            if selectedPreviewFile != oldValue {
                stopListening()
                audition = nil
                selectedCut = selectedPreviewEntry?.plan == nil ? nil : 1
            }
        }
    }
    var selectedCut: Int? {
        // A preview audition belongs to one cut. Stop it when selection moves so the output and
        // highlighted cut do not disagree.
        didSet { if selectedCut != oldValue { stopListening() } }
    }
    private(set) var listening = false
    private(set) var isPreparingAudio = false
    private(set) var listeningError: String?
    @ObservationIgnored private var splitID = UUID()
    var progress: BatchSplit.Progress? {
        didSet {
            guard let progress, job.running else { return }
            job.total = progress.fileCount
            job.completed = progress.fileNumber - 1
            let label = progress.isMovingOriginals ? "Checking original " : showingPreview ? "Checking " : "Splitting "
            job.activity = label + progress.file.lastPathComponent
        }
    }
    var report: BatchSplit.Report?
    var results: [Result] = []
    var selectedResult: URL?

    private var sourceFolders: [URL] = []
    private var lastRun: (options: BatchSplitPreset.Options, preview: BatchSplit.Preview?)?
    private let announce: (String) -> Void
    @ObservationIgnored private let player: any WaveformPlayback
    @ObservationIgnored private var audition: BatchSplit.Audition?
    @ObservationIgnored private(set) var auditionTask: Task<Void, Never>?
    @ObservationIgnored private var closed = false

    init(job: ToolWork, announce: ((String) -> Void)? = nil, player: any WaveformPlayback = AudioTransport(),
         defaults: UserDefaults = .standard) {
        detection = DetectionTool.split.options(defaults)
        self.job = job
        self.announce = announce ?? EditorSpeech().speak
        self.player = player
    }

    func criterion(locale: Locale) -> BatchSplit.Criterion? {
        switch mode {
        case .count:
            guard let value = Self.wholeNumber(count, locale: locale), value >= 2 else { return nil }
            return .pieceCount(value)
        case .duration:
            guard let value = Self.positiveSeconds(duration, locale: locale) else { return nil }
            return .duration(seconds: value)
        case .cues: return .cues
        }
    }

    func options(locale: Locale) -> BatchSplitPreset.Options? {
        guard let criterion = criterion(locale: locale), naming.isValid else { return nil }
        var silence: BatchSplit.SilenceSnap?
        if mode != .cues && snapToSilence {
            guard let seconds = Self.positiveSeconds(searchSeconds, locale: locale) else { return nil }
            silence = .init(searchSeconds: seconds, detection: detection == DetectionTool.split.factory ? nil : detection)
        }
        return .init(criterion: criterion, silence: silence, naming: naming.normalized)
    }

    func apply(_ options: BatchSplitPreset.Options, locale: Locale) {
        switch options.criterion {
        case .pieceCount(let value):
            mode = .count
            count = value.formatted(.number.locale(locale).grouping(.never))
        case .duration(let seconds):
            mode = .duration
            duration = Self.secondsText(seconds, locale: locale)
        case .cues: mode = .cues
        }
        snapToSilence = options.silence != nil && mode != .cues
        if let silence = options.silence {
            searchSeconds = Self.secondsText(silence.searchSeconds, locale: locale)
            detection = silence.detection ?? DetectionTool.split.factory
        }
        naming = options.naming
    }

    private static func secondsText(_ seconds: Double, locale: Locale) -> String {
        seconds.formatted(.number.locale(locale).grouping(.never).precision(.significantDigits(1...17)))
    }

    static func positiveSeconds(_ text: String, locale: Locale) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = input.components(separatedBy: locale.decimalSeparator ?? ".")
        guard parts.count <= 2, parts.contains(where: Self.isDigits), parts.allSatisfy({ $0.isEmpty || Self.isDigits($0) }),
              let value = try? Double(input, format: .number.locale(locale), lenient: false), value.isFinite, value > 0 else { return nil }
        return value
    }

    static func wholeNumber(_ text: String, locale: Locale) -> Int? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isDigits(input) else { return nil }
        return try? Int(input, format: .number.locale(locale), lenient: false)
    }

    private static func isDigits(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains)
    }

    func addFiles(_ urls: [URL]) {
        guard !closed, !job.running else { return }
        job.outputs = []
        appendInputs(urls)
    }

    func addFolder(_ folder: URL) {
        guard !closed else { return }
        let recursive = includeSubfolders
        job.run(count: 1) { _ in
            let urls = try await BatchInputs.files(in: folder, recursive: recursive)
            try Task.checkCancellation()
            if urls.isEmpty {
                let message = "No audio files were found in this folder."
                self.job.outputs = [.init(text: message)]
                self.announce(message)
            } else {
                self.sourceFolders.append(folder)
                let added = self.appendInputs(urls)
                self.announce(added == 0 ? "These files are already in the list." : "Files added. \(self.inputCount)")
            }
        }
    }

    var inputCount: String {
        inputs.count == 1 ? "1 input file" : "\(inputs.count.formatted()) input files"
    }

    @discardableResult private func appendInputs(_ urls: [URL]) -> Int {
        var known = Set(inputs.map(\.standardizedFileURL))
        let added = urls.filter { known.insert($0.standardizedFileURL).inserted }
        inputs.append(contentsOf: added)
        return added.count
    }

    func removeSelectedInput() {
        guard !job.running, let selectedInput, let index = inputs.firstIndex(of: selectedInput) else { return }
        inputs.remove(at: index)
        self.selectedInput = inputs.isEmpty ? nil : inputs[min(index, inputs.count - 1)]
    }

    func start(in folder: URL, options: BatchSplitPreset.Options, trash: Bool, preview: BatchSplit.Preview? = nil) {
        guard !closed, !job.running, !inputs.isEmpty else { return }
        let files = inputs
        let folders = sourceFolders
        // Keep the exact options and approved preview before clearing the setup display. A retry
        // can recover manual decisions from this run.
        lastRun = (options, preview)
        clearPreview()
        showingPreview = false
        showingResults = true
        let id = UUID()
        splitID = id
        job.run(count: files.count, destination: folder) { work in
            let result = await BatchSplit.run(
                inputs: files, outputFolder: folder, criterion: options.criterion, trashOriginals: trash,
                sourceFolders: folders, silence: options.silence, naming: options.naming, preview: preview,
                canTrash: Self.canTrash,
                progress: { self.progress = $0 }
            )
            if !self.closed { self.finish(result) }
            // A warning about moving an original to the Trash does not
            // invalidate its output folder. Offer to retry only input files
            // whose pieces have not already been published.
            let state: DocumentActivity.State = result.cancelled ? .cancelled : result.failures.isEmpty ? .completed : .attention
            let published = result.completed.map(\.folder)
            let attempted = Set(result.completed.map(\.file) + result.failures.map(\.file))
            work.total = files.count
            work.completed = attempted.count
            let firstIssue = result.failures.first.map { " " + $0.message } ?? ""
            let summary = self.closed ? String(published.count) + " output folders saved." : self.summary + firstIssue
            let retry: (() -> Bool)? = self.closed || self.retryInputs.isEmpty ? nil : { [weak owner = self] in
                guard let owner, owner.splitID == id, owner.canRetryFailedFiles else { return false }
                owner.retryFailedFiles(locale: .current)
                return true
            }
            work.reportResult(state, message: summary, outputs: published,
                              recovery: state == .completed ? "" : "Check the split results. Already saved folders are excluded from retry.",
                              retryTitle: "Retry Failed Files", retry: retry)
        }
    }

    func previewBatch(_ options: BatchSplitPreset.Options, retainingAdjustmentsFrom previous: BatchSplit.Preview? = nil) {
        guard !closed, !job.running, !inputs.isEmpty else { return }
        let files = inputs, folders = sourceFolders
        showingPreview = true
        previewOptions = options
        progress = nil
        job.run(count: files.count) { _ in
            let preview = try await BatchSplit.preview(
                inputs: files, criterion: options.criterion, silence: options.silence, naming: options.naming,
                sourceFolders: folders, retainingAdjustmentsFrom: previous,
                canTrash: Self.canTrash, progress: { self.progress = $0 }
            )
            try Task.checkCancellation()
            self.preview = preview
            self.selectedPreviewFile = (preview.entries.first { $0.plan != nil } ?? preview.entries.first)?.file
            self.job.completed = files.count
            if preview.entries.contains(where: { $0.plan == nil }) { self.job.needsReview(self.previewSummary) }
            self.announce(self.previewSummary)
        }
    }

    private static func canTrash(_ file: URL) -> Bool {
        NSDocumentController.shared.document(for: file) == nil
    }

    var previewSummary: String {
        guard let preview else { return "" }
        let ready = preview.entries.filter { $0.plan != nil }.count
        let issues = preview.entries.count - ready
        let prepared = ready == 1 ? "1 file ready." : "\(ready.formatted()) files ready."
        let remaining = issues == 1 ? " 1 file needs attention." : " \(issues.formatted()) files need attention."
        let clearedCount = preview.clearedAdjustments.count
        let cleared = clearedCount == 1 ? " Manual cut adjustments cleared for 1 changed or unavailable file."
            : " Manual cut adjustments cleared for \(clearedCount.formatted()) changed or unavailable files."
        return prepared + (issues > 0 ? remaining : "") + (clearedCount > 0 ? cleared : "")
    }

    var estimatedOutputBytes: Int64? {
        guard let preview else { return nil }
        return preview.entries.reduce(nil) { total, entry in
            guard let size = entry.estimatedBytes else { return total }
            let (sum, overflow) = (total ?? 0).addingReportingOverflow(size)
            return overflow ? .max : sum
        }
    }

    var selectedPreviewEntry: BatchSplit.Preview.Entry? {
        preview?.entries.first { $0.file == selectedPreviewFile }
    }

    var cutAdjustment: CutAdjustment? {
        guard !closed, !job.running, showingPreview, let number = selectedCut,
              let entry = selectedPreviewEntry, let plan = entry.plan, let sampleRate = entry.sampleRate,
              let allowed = plan.allowedFrames(forCut: number), allowed.lowerBound < allowed.upperBound else { return nil }
        return .init(file: entry.file, number: number, frame: plan[number - 1].upperBound,
                     allowedFrames: allowed, sampleRate: sampleRate)
    }

    func moveCut(_ adjustment: CutAdjustment, to frame: Int) throws {
        // The move sheet may have been opened for an older cut. Compare its source, index and
        // bounds with the current preview before writing a new position.
        guard let current = cutAdjustment, current.file == adjustment.file, current.number == adjustment.number,
              current.frame == adjustment.frame, current.allowedFrames == adjustment.allowedFrames, let preview else {
            throw ToolFailure.problem("The selected cut changed. Close this sheet and choose the cut again.")
        }
        let moved = try preview.movingCut(adjustment.number, for: adjustment.file, toFrame: frame)
        stopListening()
        self.preview = moved
        let time = EditorTime.spoken(frame, rate: adjustment.sampleRate, units: "seconds")
        announce("Cut \(adjustment.number.formatted()) moved to sample frame \(frame.formatted()), \(time).")
    }

    var canListen: Bool {
        guard !job.running, !listening, let selectedCut, let plan = selectedPreviewEntry?.plan else { return false }
        return (1..<plan.count).contains(selectedCut)
    }

    func listenToCut() {
        guard canListen, let entry = selectedPreviewEntry, let cut = selectedCut else { return }
        let audition = audition ?? BatchSplit.Audition()
        self.audition = audition
        let folders = sourceFolders
        isPreparingAudio = true
        listening = true
        listeningError = nil
        auditionTask = Task { [weak self] in
            do {
                let audio = try await audition.clip(for: entry, cut: cut, sourceFolders: folders)
                try Task.checkCancellation()
                // The excerpt may take time to load. Start playback only after cancellation has
                // been checked for this audition.
                try self?.startListening(to: audio)
                while self?.player.isRunning == true { try await Task.sleep(for: .milliseconds(100)) }
                guard !Task.isCancelled else { return }
                let interrupted = self?.player.interrupted == true
                self?.stopListening()
                if interrupted { self?.reportListeningError("Audio playback stopped. Check the output device and try again.") }
            } catch {
                guard !Task.isCancelled else { return }
                self?.stopListening()
                self?.reportListeningError(error.localizedDescription)
            }
        }
    }

    private func startListening(to audio: AudioClip) throws {
        guard !closed else { throw CancellationError() }
        try player.start(audio, at: 0, rate: 1, until: audio.frameCount, selectedChannels: nil, sequence: nil)
        isPreparingAudio = false
    }

    private func reportListeningError(_ message: String) {
        listeningError = message
        announce(message)
    }

    func stopListening() {
        auditionTask?.cancel()
        auditionTask = nil
        if listening { player.stop() }
        listening = false
        isPreparingAudio = false
        listeningError = nil
    }

    private func clearPreview() {
        stopListening()
        audition = nil
        selectedPreviewFile = nil
        selectedCut = nil
        preview = nil
        previewOptions = nil
        progress = nil
    }

    func close() {
        closed = true
        job.cancel()
        clearPreview()
    }

    isolated deinit { auditionTask?.cancel(); if listening { player.stop() } }

    func finish(_ report: BatchSplit.Report) {
        self.report = report
        let failures = Dictionary(grouping: report.failures, by: \.file)
        let completed = Dictionary(report.completed.map { ($0.file, $0) }, uniquingKeysWith: { first, _ in first })
        results = inputs.compactMap { file in
            let messages = failures[file, default: []].map(\.message)
            if let output = completed[file] {
                let pieces = "\(output.pieceCount.formatted()) pieces saved"
                let detail = output.originalTrashed ? pieces + ". Original moved to the Trash." : pieces + "."
                return Result(file: file, folder: output.folder, details: ([detail] + messages).joined(separator: " "))
            }
            guard !messages.isEmpty else { return nil }
            return Result(file: file, folder: nil, details: messages.joined(separator: " "))
        }
        selectedResult = results.first(where: { $0.folder != nil })?.file
        let trashed = Set(report.completed.filter(\.originalTrashed).map(\.file))
        inputs.removeAll { trashed.contains($0) }
        if let selectedInput, trashed.contains(selectedInput) { self.selectedInput = nil }
        trashOriginals = false
        announce(summary)
    }

    var summary: String {
        guard let report else { return "" }
        let count = report.completed.count
        let saved = count == 1 ? "1 file split." : "\(count.formatted()) files split."
        let trashed = report.completed.filter(\.originalTrashed).count
        let moved = trashed == 1 ? " 1 original moved to the Trash." : " \(trashed.formatted()) originals moved to the Trash."
        let failures = Set(report.failures.map(\.file)).count
        let issues = failures == 1 ? " 1 file needs attention." : " \(failures.formatted()) files need attention."
        return (report.cancelled ? "Batch cancelled. " : "") + saved + (trashed > 0 ? moved : "") + (failures > 0 ? issues : "")
    }

    var selectedOutput: URL? {
        results.first(where: { $0.file == selectedResult })?.folder
    }

    var canRetryFailedFiles: Bool {
        !closed && !job.running && showingResults && lastRun != nil && !retryInputs.isEmpty
    }

    private var retryInputs: [URL] {
        guard let report else { return [] }
        let completed = Set(report.completed.map { $0.file.standardizedFileURL.path })
        // Some warnings accompany successfully published pieces. Exclude those sources from retry
        // so their finished pieces are not exported twice.
        let failed = Set(report.failures.map { $0.file.standardizedFileURL.path }).subtracting(completed)
        return BatchSplit.uniqueInputs(inputs).filter { failed.contains($0.standardizedFileURL.path) }
    }

    func retryFailedFiles(locale: Locale) {
        guard !closed, !job.running, showingResults, let lastRun else { return }
        let files = retryInputs
        guard !files.isEmpty else { return }
        let paths = Set(files.map { $0.standardizedFileURL.path })
        let previous = lastRun.preview
        let hasManualCuts = previous?.entries.contains {
            paths.contains($0.file.standardizedFileURL.path) && $0.plan?.hasUserAdjustments == true
        } == true

        backToSetup()
        inputs = files
        selectedInput = files.first
        trashOriginals = false
        apply(lastRun.options, locale: locale)
        // Rebuild the preview when a retry needs to recover cut adjustments. The preview validates
        // whether those adjustments still apply to each file.
        if hasManualCuts {
            previewBatch(lastRun.options, retainingAdjustmentsFrom: previous)
        } else {
            announce("Ready to retry \(inputCount).")
        }
    }

    func backToSetup() {
        guard !job.running else { return }
        clearPreview()
        lastRun = nil
        showingPreview = false
        showingResults = false
        report = nil
        progress = nil
        results = []
        selectedResult = nil
        job.outputs = []
    }
}
