import AppKit
import Synchronization

enum ProjectListeningPreview {
    static let preferenceKey = "projectQuickLookAudio"
    static let maximumSeconds = 8
    static let encoder = EncoderSettings(encoding: .wave, sampleRate: 44_100, channels: 2,
                                         sampleType: .int16, includeTags: false, includeArtwork: false, includeCues: false)

    @concurrent static func render(_ project: TimelineProject) async -> AudioClip? {
        guard project.duration > 0, project.sampleRate.isFinite, (1...768_000).contains(project.sampleRate) else { return nil }
        // Generate the optional listening preview alongside a timeout. Project saving can proceed
        // without the preview if it cannot be produced in time.
        return await withTaskGroup(of: AudioClip?.self) { group in
            group.addTask {
                do {
                    let source = ExportSource.timeline(project, [], selection: 0..<min(project.duration, Int(project.sampleRate * Double(maximumSeconds))))
                    guard let item = try source.items(scope: .project, documentName: "Listening Preview",
                                                      interval: .init(time: .brackets)).first else { return nil }
                    let missing = try await PluginCatalog.unavailable(in: project.pluginDescriptors)
                    return try await source.render(item, scope: .project, unavailable: missing)
                } catch { return nil }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(15))
                return nil
            }
            let result = await group.next() ?? nil
            // Once the render or timeout returns, cancel the other child. The render cooperates
            // through normal cancellation at its block boundaries.
            group.cancelAll()
            return result
        }
    }
}

/// AppKit's background writer must see the exact revision used to render the excerpt.
@MainActor final class ProjectPreviewSave {
    struct Prepared: Sendable {
        let project: TimelineProject
        let audio: AudioClip?
    }

    nonisolated let contents = Mutex<Prepared?>(nil)
    private nonisolated let destination = Mutex<SaveDestination?>(nil)
    private var preparation: Task<Void, Never>?
    private var restoreEditing: (() -> Void)?
    var isPreparing: Bool { preparation != nil }

    nonisolated init() {}

    /// Both kinds of project document can wait for a listening preview
    /// before AppKit starts the save. Retain the approved revision across
    /// that wait and through the background writer.
    func begin(at target: SaveDestination) {
        destination.withLock { $0 = target }
    }

    func prepare(_ project: TimelineProject, in timeline: TimelineSession?, completion: @escaping (Bool) -> Void) {
        let wasBusy = timeline?.busy
        timeline?.busy = true
        restoreEditing = { [weak timeline] in
            if let wasBusy { timeline?.busy = wasBusy }
        }
        preparation = WorkingFolders.task(in: timeline?.defaults ?? .standard) { [self] in
            let audio = await ProjectListeningPreview.render(project)
            preparation = nil
            guard !Task.isCancelled else { finish(); completion(false); return }
            // Transfer the excerpt with the exact project snapshot used to render it. AppKit's
            // background writer reads both together from the lock.
            contents.withLock { $0 = Prepared(project: project, audio: audio) }
            completion(true)
        }
    }

    func cancel() { preparation?.cancel() }

    func finish() {
        destination.withLock { $0 = nil }
        contents.withLock { $0 = nil }
        restoreEditing?()
        restoreEditing = nil
    }

    nonisolated func write(_ operation: NSDocument.SaveOperationType, to url: URL, withoutPreview: () throws -> Void) throws {
        guard operation == .saveOperation || operation == .saveAsOperation || operation == .saveToOperation else {
            try withoutPreview()
            return
        }
        let target = destination.withLock { $0 }
        // AppKit normally supplies a temporary URL. The archive itself
        // checks its own URL, so guard the real destination separately.
        if let target {
            if target.url != url { try TimelineArchive.validateReplacement(target) }
            else { try target.requireUnchanged() }
        }
        if let value = contents.withLock({ $0 }) {
            try TimelineArchive.write(value.project, to: url, listeningPreview: value.audio)
        } else {
            try withoutPreview()
        }
        if let target, target.url != url { try target.requireUnchanged() }
    }
}
