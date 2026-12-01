import AudioToolbox
import Foundation

extension BatchSplit {
    struct Preview: Sendable {
        struct Entry: Identifiable, Sendable {
            var id: URL { file }
            let file: URL
            var prepared: PreparedSource?
            var estimatedBytes: Int64?
            var problem: String?
            var trashIneligibility: String?
            var cutNames: [Int: String] = [:]

            var plan: BatchSplitPlan? { prepared?.plan }
            var sampleRate: Double? { prepared?.sampleRate }
            var encoding: AudioEncoding? { prepared?.settings.encoding }
            var trashEligible: Bool { prepared != nil && trashIneligibility == nil }

            /// Cuts are numbered for the user, starting with the boundary after the first piece.
            func cutName(at cut: Int) -> String? {
                cutNames[cut]
            }
        }

        let entries: [Entry]
        let clearedAdjustments: [URL]
        private let criterion: Criterion
        private let silence: SilenceSnap?
        private let naming: Naming

        fileprivate init(entries: [Entry], clearedAdjustments: [URL], criterion: Criterion, silence: SilenceSnap?, naming: Naming) {
            self.entries = entries
            self.clearedAdjustments = clearedAdjustments
            self.criterion = criterion
            self.silence = silence
            self.naming = naming
        }

        func matches(files: [URL], criterion: Criterion, silence: SilenceSnap?, naming: Naming) -> Bool {
            matches(criterion: criterion, silence: silence, naming: naming) &&
                entries.count == files.count && zip(entries, files).allSatisfy { entry, file in
                    entry.file.standardizedFileURL.path == file.standardizedFileURL.path
                }
        }

        fileprivate func matches(criterion: Criterion, silence: SilenceSnap?, naming: Naming) -> Bool {
            self.criterion == criterion && self.silence == silence && self.naming == naming
        }

        func movingCut(_ cut: Int, for file: URL, toFrame frame: Int) throws -> Self {
            guard let index = entries.firstIndex(where: { $0.file == file }), var prepared = entries[index].prepared else {
                throw ToolFailure.problem("Choose a file with proposed cuts.")
            }
            prepared.plan = try prepared.plan.movingCut(cut, toFrame: frame)
            var entries = entries
            entries[index].prepared = prepared
            return Self(entries: entries, clearedAdjustments: clearedAdjustments, criterion: criterion, silence: silence, naming: naming)
        }
    }

    struct PreparedSource: Sendable {
        let revision: FileRevision
        var plan: BatchSplitPlan
        let sampleRate: Double
        let channels: Int
        let settings: EncoderSettings

        func verify(_ file: URL) throws {
            // Verify the file revision before reusing cut coordinates from the preview. The same
            // URL can now contain another recording.
            guard (try? FileRevision(file)) == revision else {
                throw ToolFailure.problem("The original changed or is unavailable. Preview the batch again.")
            }
        }

        func read(_ file: URL) throws -> AudioClip {
            try verify(file)
            let clip = try AudioFiles.read(file)
            try verify(file)
            guard clip.frameCount == plan.frameCount, clip.sampleRate == sampleRate, clip.channelCount == channels else {
                throw AudioEditError.unreadableAudio
            }
            return clip
        }
    }

    @concurrent static func preview(
        inputs: [URL], criterion: Criterion, silence: SilenceSnap? = nil, naming: Naming = .init(),
        sourceFolders: [URL] = [], retainingAdjustmentsFrom previous: Preview? = nil,
        canTrash: @MainActor @Sendable (URL) -> Bool = { _ in true },
        progress: @MainActor @Sendable (Progress) -> Void = { _ in }
    ) async throws -> Preview {
        let naming = naming.normalized
        try naming.validate()
        let files = uniqueInputs(inputs)
        let previousAdjustments = Dictionary(uniqueKeysWithValues: (previous?.entries ?? []).compactMap { entry in
            entry.plan?.hasUserAdjustments == true ? (entry.file.standardizedFileURL.path, entry) : nil
        })
        let optionsMatch = previous?.matches(criterion: criterion, silence: silence, naming: naming) == true
        let scopes = sourceFolders.filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in scopes { url.stopAccessingSecurityScopedResource() } }

        var entries: [Preview.Entry] = []
        var clearedAdjustments: [URL] = []
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            await progress(.init(file: file, fileNumber: index + 1, fileCount: files.count))
            try Task.checkCancellation()
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let previousEntry = previousAdjustments[file.standardizedFileURL.path]
            do {
                let revision = try FileRevision(file)
                let clip = try AudioFiles.read(file)
                let adjustedPlan: BatchSplitPlan?
                // Carry manual edits into a new preview only when the split options and the
                // underlying audio still match.
                if optionsMatch, let previousSource = previousEntry?.prepared,
                   previousSource.revision == revision, previousSource.plan.frameCount == clip.frameCount,
                   previousSource.sampleRate == clip.sampleRate, previousSource.channels == clip.channelCount {
                    adjustedPlan = previousSource.plan
                } else {
                    adjustedPlan = nil
                }
                let plan = try adjustedPlan ?? BatchSplitPlan.make(criterion, silence: silence, clip: clip)
                let settings = outputSettings(for: file, clip: clip)
                let prepared = PreparedSource(revision: revision, plan: plan, sampleRate: clip.sampleRate,
                                              channels: clip.channelCount, settings: settings)
                let estimate = estimatedBytes(for: clip, prepared: prepared)
                var ineligibility: String?
                if !(await canTrash(file)) {
                    ineligibility = "The original was open in AUdit during the preview."
                } else if !FileManager.default.isWritableFile(atPath: file.deletingLastPathComponent().path) {
                    ineligibility = "The original’s folder could not be written to during the preview."
                }
                try Task.checkCancellation()
                try prepared.verify(file)
                if previousEntry != nil && adjustedPlan == nil { clearedAdjustments.append(file) }
                var cutNames: [Int: String] = [:]
                if criterion == .cues {
                    var cut = 0
                    // Name only interior cuts. Markers at start or EOF already coincide with the
                    // outer boundaries and produce no additional section.
                    for cue in clip.cuePoints where cue.frame > 0 && cue.frame < clip.frameCount {
                        cut += 1
                        if !cue.name.isEmpty { cutNames[cut] = cue.name }
                    }
                }
                entries.append(.init(file: file, prepared: prepared, estimatedBytes: estimate,
                                     trashIneligibility: ineligibility, cutNames: cutNames))
            } catch {
                try Task.checkCancellation()
                if previousEntry != nil { clearedAdjustments.append(file) }
                entries.append(.init(file: file, prepared: nil, problem: error.localizedDescription))
            }
        }
        try Task.checkCancellation()
        return Preview(entries: entries, clearedAdjustments: clearedAdjustments, criterion: criterion, silence: silence, naming: naming)
    }

    private static func estimatedBytes(for clip: AudioClip, prepared: PreparedSource) -> Int64 {
        let settings = prepared.settings
        let payload: Double
        switch settings.encoding {
        case .wave, .aiff:
            let bits = settings.floatDepth(for: clip) ?? settings.integerDepth(for: clip)
            payload = Double(clip.frameCount) * Double(clip.channelCount) * Double((bits + 7) / 8)
        default:
            // The size of an independently encoded lossless piece depends on its samples.
            payload = Double(prepared.revision.size)
        }
        let artworkBytes = Double(clip.sourceFormat?.fileInformation?.values.artwork?.count ?? 0)
        let estimate = payload + Double(prepared.plan.count) * (4_096 + artworkBytes)
        return Int64(exactly: estimate.rounded(.up)) ?? .max
    }

    /// Keep only the source being auditioned. The playback clip owns just the copied excerpt.
    actor Audition {
        private var source: (file: URL, revision: FileRevision, clip: AudioClip)?

        func clip(for entry: Preview.Entry, cut: Int, sourceFolders: [URL] = []) throws -> AudioClip {
            try Task.checkCancellation()
            guard let prepared = entry.prepared, cut > 0, cut < prepared.plan.count else {
                throw ToolFailure.problem("Choose a cut to audition.")
            }
            let scopes = (sourceFolders + [entry.file]).filter { $0.startAccessingSecurityScopedResource() }
            defer { for url in scopes { url.stopAccessingSecurityScopedResource() } }
            let clip: AudioClip
            if let source, source.file == entry.file, source.revision == prepared.revision {
                try prepared.verify(entry.file)
                clip = source.clip
            } else {
                source = nil
                clip = try prepared.read(entry.file)
                source = (entry.file, prepared.revision, clip)
            }
            let frame = prepared.plan[cut - 1].upperBound
            let context = Int((clip.sampleRate * 2).rounded(.up))
            let start = max(0, frame - context)
            let end = frame + min(context, clip.frameCount - frame)
            let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
            let blockSize = max(1, 32_768 / clip.channelCount)
            for lower in stride(from: start, to: end, by: blockSize) {
                try Task.checkCancellation()
                try spool.append(clip.interleaved(lower..<min(lower + blockSize, end)))
            }
            var excerpt = try spool.finish()
            if let layout = clip.sourceFormat?.channelLayout {
                excerpt.sourceFormat = .init(fileExtension: "", formatID: kAudioFormatLinearPCM, bits: 64,
                                             floatingPoint: true, metadata: [:], channelLayout: layout)
            }
            try prepared.verify(entry.file)
            try Task.checkCancellation()
            return excerpt
        }
    }
}
