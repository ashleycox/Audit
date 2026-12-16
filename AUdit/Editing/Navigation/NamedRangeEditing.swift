import Foundation

@MainActor protocol NamedRangeEditing: AnyObject {
    var namedRanges: [TimelineNamedRange] { get }
    var namedRangeFrameCount: Int { get }
    var rate: Double { get }
    var auditioningNamedRange: Bool { get }
    var canExportNamedRanges: Bool { get }
    func canUseNamedRange(_ range: TimelineNamedRange) -> Bool
    @discardableResult func recallNamedRange(_ range: TimelineNamedRange) -> Bool
    func renameNamedRange(_ range: TimelineNamedRange, to name: String) -> Bool
    func resizeNamedRange(_ range: TimelineNamedRange, to frames: Range<Int>)
    func deleteNamedRange(_ range: TimelineNamedRange)
    func auditionNamedRange(_ range: TimelineNamedRange, looping: Bool)
    func revealNamedRange(_ range: TimelineNamedRange)
    func stopNamedRangeAudition()
    func exportNamedRange(_ range: TimelineNamedRange) -> MultipleExportOptions?
    func exportNamedRanges() -> MultipleExportOptions?
}

extension EditorSession: NamedRangeEditing {
    var namedRanges: [TimelineNamedRange] { clip.namedRanges }
    var namedRangeFrameCount: Int { clip.frameCount }
    var rate: Double { clip.sampleRate }

    func saveNamedRange(_ name: String, frames: Range<Int>) -> Bool {
        guard !isBusy, frames.upperBound <= clip.frameCount,
              let range = TimelineNamedRange(name: name, frames: frames) else { return false }
        installNamedRanges(namedRanges + [range], action: "Save Named Range")
        return true
    }

    func canUseNamedRange(_ range: TimelineNamedRange) -> Bool {
        !isBusy && namedRanges.contains(range)
    }

    @discardableResult func recallNamedRange(_ range: TimelineNamedRange) -> Bool {
        guard canUseNamedRange(range) else { return false }
        select(range.frames)
        speech.speak("Selected \(range.name). " + speech.positionText("Start", frame: range.frames.lowerBound, rate: rate)
                     + ". " + speech.positionText("Finish", frame: range.frames.upperBound, rate: rate))
        return true
    }

    @discardableResult func renameNamedRange(_ range: TimelineNamedRange, to name: String) -> Bool {
        guard canUseNamedRange(range), let renamed = TimelineNamedRange(id: range.id, name: name, frames: range.frames) else { return false }
        installNamedRanges(namedRanges.map { $0.id == range.id ? renamed : $0 }, action: "Rename Named Range")
        return true
    }

    func resizeNamedRange(_ range: TimelineNamedRange, to frames: Range<Int>) {
        guard canUseNamedRange(range), frames.upperBound <= clip.frameCount, let resized = range.withFrames(frames) else { return }
        installNamedRanges(namedRanges.map { $0.id == range.id ? resized : $0 }, action: "Set Named Range Bounds")
    }

    func deleteNamedRange(_ range: TimelineNamedRange) {
        guard canUseNamedRange(range) else { return }
        installNamedRanges(namedRanges.filter { $0.id != range.id }, action: "Delete Named Range")
    }

    func revealNamedRange(_ range: TimelineNamedRange) {
        guard canUseNamedRange(range) else { return }
        setViewportByUser(range.frames)
    }

    func auditionNamedRange(_ range: TimelineNamedRange, looping: Bool) {
        guard canUseNamedRange(range) else { return }
        do {
            let sequence = looping ? try PlaybackSequence([range.frames], repeatBeginningAt: 0) : nil
            startNamedRangeAudition(range.frames, sequence: sequence)
        } catch { present(error) }
    }

    func stopNamedRangeAudition() {
        if auditioningNamedRange { halt(state: "Stopped") }
    }

    var canExportNamedRanges: Bool { !isBusy && !namedRanges.isEmpty }

    func exportNamedRanges() -> MultipleExportOptions? {
        guard canExportNamedRanges else { return nil }
        return makeRangeExport(selection, name: (displayName as NSString).deletingPathExtension, interval: .init(time: .namedRanges))
    }

    func exportNamedRange(_ range: TimelineNamedRange) -> MultipleExportOptions? {
        guard canUseNamedRange(range) else { return nil }
        return makeRangeExport(range.frames, name: range.name, interval: .init(time: .brackets))
    }

    // Give the export its own source with the requested brackets so the document retains its
    // current selection.
    private func makeRangeExport(_ brackets: Range<Int>, name: String, interval: ExportInterval) -> MultipleExportOptions {
        MultipleExportOptions(source: .waveform(clip, brackets, selectedChannels), name: name, initial: .sound,
                              folder: analysisDocument?.fileURL?.deletingLastPathComponent(), defaults: defaults,
                              initialInterval: interval)
    }
}
