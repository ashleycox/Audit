import Foundation

extension TimelineSession: NamedRangeEditing {
    var namedRanges: [TimelineNamedRange] { project.namedRanges }
    var namedRangeFrameCount: Int { duration }

    @discardableResult func saveNamedRange(_ name: String, frames: Range<Int>) -> Bool {
        // Require a valid interval within the current project before recording the name as an
        // undoable edit.
        guard editingAvailable, !captureStarting, frames.upperBound <= duration,
              let range = TimelineNamedRange(name: name, frames: frames) else { return false }
        var next = project
        next.namedRanges.append(range)
        return commit(next, action: "Save Named Range")
    }

    func canUseNamedRange(_ range: TimelineNamedRange) -> Bool {
        editingAvailable && !captureStarting && project.namedRanges.contains(range)
    }

    @discardableResult func recallNamedRange(_ range: TimelineNamedRange) -> Bool {
        guard canUseNamedRange(range) else { return false }
        selection = range.frames
        speech.speak("Selected \(range.name). " + speech.positionText("Start", frame: range.frames.lowerBound, rate: rate) +
                     ". " + speech.positionText("Finish", frame: range.frames.upperBound, rate: rate))
        return true
    }

    @discardableResult func renameNamedRange(_ range: TimelineNamedRange, to name: String) -> Bool {
        guard canUseNamedRange(range), let index = project.namedRanges.firstIndex(of: range),
              let renamed = TimelineNamedRange(id: range.id, name: name, frames: range.frames) else { return false }
        guard renamed != range else { return true }
        var next = project
        next.namedRanges[index] = renamed
        return commit(next, action: "Rename Named Range")
    }

    func deleteNamedRange(_ range: TimelineNamedRange) {
        guard canUseNamedRange(range) else { return }
        var next = project
        next.namedRanges.removeAll { $0.id == range.id }
        commit(next, action: "Delete Named Range")
    }

    func resizeNamedRange(_ range: TimelineNamedRange, to frames: Range<Int>) {
        guard canUseNamedRange(range), frames.upperBound <= duration, let resized = range.withFrames(frames),
              resized != range, let index = project.namedRanges.firstIndex(of: range) else { return }
        var next = project
        next.namedRanges[index] = resized
        commit(next, action: "Set Named Range Bounds")
    }

    func revealNamedRange(_ range: TimelineNamedRange) {
        guard canUseNamedRange(range) else { return }
        setTimelineViewport(range.frames)
    }

    func auditionNamedRange(_ range: TimelineNamedRange, looping: Bool) {
        guard canUseNamedRange(range) else { return }
        do {
            let sequence = looping ? try PlaybackSequence([range.frames], repeatBeginningAt: 0) : nil
            play(1, from: range.frames.lowerBound, until: range.frames.upperBound,
                 purpose: .namedRange(project, looping: looping), sequence: sequence)
        } catch { errorMessage = error.localizedDescription }
    }

    var auditioningNamedRange: Bool {
        switch status {
        case "Preparing playback", "Auditioning named range", "Looping named range":
            if case .namedRange = playbackPurpose { return true }
            return false
        default: return false
        }
    }

    func stopNamedRangeAudition() {
        guard auditioningNamedRange else { return }
        halt()
        status = "Stopped"
    }

    func exportNamedRange(_ range: TimelineNamedRange) -> MultipleExportOptions? {
        guard canUseNamedRange(range) else { return nil }
        let source = ExportSource.timeline(project, selectedTracks, selection: range.frames)
        guard source.canChooseRange(in: .project) else { return nil }
        return MultipleExportOptions(source: source, name: range.name, initial: .project,
                                     folder: analysisDocument?.fileURL?.deletingLastPathComponent(), defaults: defaults,
                                     initialInterval: ExportInterval(time: .brackets))
    }

    var canExportNamedRanges: Bool {
        editingAvailable && !captureStarting && !namedRanges.isEmpty && ExportSource.timeline(project, selectedTracks).canChooseRange(in: .project)
    }

    func exportNamedRanges() -> MultipleExportOptions? {
        guard canExportNamedRanges else { return nil }
        let document = analysisDocument
        let name = document?.fileURL?.deletingPathExtension().lastPathComponent ?? document?.displayName ?? "Project"
        return MultipleExportOptions(source: .timeline(project, selectedTracks, selection: selection), name: name, initial: .project,
                                     folder: document?.fileURL?.deletingLastPathComponent(), defaults: defaults,
                                     initialInterval: .init(time: .namedRanges))
    }
}
