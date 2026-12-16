import AppKit
import Observation

@MainActor @Observable final class ClipboardSlots {
    enum Action: String { case recall, play, reveal, paste, mix, replace, overwrite }
    let target: SelectionEndsTarget
    let storage: ClipboardLibrary
    let audition: AuditionPlayback
    var items = [Int: ClipboardLibrary.Item]()
    private(set) var unreadable = Set<Int>()
    var damaged: Bool { selected.map(unreadable.contains) ?? false }
    var selected: Int? = 1 {
        didSet { if selected != oldValue { stop(); revealed = nil; name = item?.name ?? "" } }
    }
    var name = ""
    var issue: String?
    private(set) var loaded = false
    var working = false
    var playing = false
    var revealed: AudioClip?
    var loop = false
    var item: ClipboardLibrary.Item? { selected.flatMap { items[$0] } }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?

    init(target: SelectionEndsTarget, storage: ClipboardLibrary = .shared, player: any WaveformPlayback = AudioTransport()) {
        self.target = target
        self.storage = storage
        self.audition = AuditionPlayback(player)
    }

    static func show(_ target: SelectionEndsTarget, in window: NSWindow? = NSApp.mainWindow) {
        guard target.canPerform(.audioClipboards) else { return }
        EditingSheet.present(EditingSheetShortcuts.clipboards, in: window) { dismiss in
            ClipboardSlotsView(model: ClipboardSlots(target: target), close: dismiss)
        }
    }

    var canStore: Bool {
        let ref = AudioClipboard.shared.reference
        return loaded && !working && !damaged && selected != nil && (ref.timeline != nil || (ref.audio?.frameCount ?? 0) > 0)
    }

    func canUse(_ action: Action) -> Bool {
        guard !working, item != nil, target.canPerform(.audioClipboards) else { return false }
        switch (action, target) {
        case (.paste, .project(let editor)):
            return editor.passageChannel == .both && (!editor.selectedTracks.isEmpty || editor.project.tracks.isEmpty)
                && !editor.project.tracks.contains { editor.selectedTracks.contains($0.id) && $0.locked }
        case (.replace, .project), (.overwrite, .project): return false
        case (.replace, _): return !target.selection.isEmpty
        default: return true
        }
    }

    func refresh() async {
        working = true
        defer { working = false }
        var result = [Int: ClipboardLibrary.Item]()
        var invalid = Set<Int>()
        for id in ClipboardLibrary.slots {
            do { result[id] = try await storage.item(id) }
            catch { invalid.insert(id) }
        }
        guard !Task.isCancelled else { return }
        loaded = true
        items = result
        unreadable = invalid
        if let active = AudioClipboard.shared.reference.activeSlot, active.revision == items[active.id]?.revision {
            selected = active.id
        }
        name = item?.name ?? ""
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        stop()
        issue = nil
        working = true
        task = Task { [weak self] in
            defer { self?.working = false; self?.task = nil }
            do { try await work() }
            catch is CancellationError {}
            catch { self?.issue = error.localizedDescription; await self?.refresh() }
        }
    }

    func store() {
        guard canStore, let id = selected else { return }
        let reference = AudioClipboard.shared.reference, revision = item?.revision, title = name
        run { [self] in
            await reference.preparation?.value
            try Task.checkCancellation()
            let audio: AudioClip
            if let prepared = reference.audio { audio = prepared }
            else if let project = reference.timeline?.slotProject {
                audio = try await TimelineMixer.render(project, within: 0..<project.duration)
            } else { throw AudioEditError.unreadableAudio }
            items[id] = try await storage.save(.init(audio: audio, timeline: reference.timeline),
                                               id: id, name: title, replacing: revision)
            if AudioClipboard.shared.reference === reference { reference.activeSlot = items[id] }
            revealed = nil
            name = items[id]?.name ?? ""
        }
    }

    func rename() {
        guard let item else { return }
        let newName = name
        run { [self] in
            items[item.id] = try await storage.rename(item, to: newName)
            let reference = AudioClipboard.shared.reference
            if reference.activeSlot?.revision == item.revision { reference.activeSlot = items[item.id] }
            name = items[item.id]?.name ?? ""
        }
    }

    func clear() {
        guard let id = selected else { return }
        let current = item
        run { [self] in
            if let current { try await storage.remove(current) }
            else if unreadable.contains(id) { try await storage.removeUnreadable(id) }
            unreadable.remove(id)
            let reference = AudioClipboard.shared.reference
            if let current, current.revision == reference.activeSlot?.revision { reference.activeSlot = nil }
            revealed = nil
            items[id] = nil
            name = ""
        }
    }

    func use(_ action: Action, close: @escaping @MainActor () -> Void) {
        guard canUse(action), let item else { return }
        let token = action == .play || action == .reveal ? nil : AudioClipboard.shared.beginWrite()
        // Loading a long slot should never move the insertion point to a
        // later beat. Keep the project clock from the button or key press.
        let insertion: Int?
        if case .project(let session) = target { insertion = session.currentPosition() }
        else { insertion = nil }
        run { [self] in
            let value = try await storage.read(item)
            try Task.checkCancellation()
            guard target.canPerform(.audioClipboards) else { throw CancellationError() }
            // Looking at a saved slot reads its waveform without recalling
            // its contents, stopping the document or moving an edit target.
            if action == .reveal { revealed = value.audio; return }
            if action == .play {
                target.stopPlayback()
                try audition.start(value.audio, continuing: false, loop: loop)
                playing = true
                clock = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(50))
                        guard !Task.isCancelled, let self else { return }
                        if !audition.player.isRunning {
                            if audition.player.interrupted { issue = "Clipboard playback stopped unexpectedly." }
                            stop()
                            return
                        }
                    }
                }
                return
            }
            // A later paste may target another document. Keep both forms
            // and let each destination decide whether it can use the clips.
            guard let token, AudioClipboard.shared.finish(value.audio, timeline: value.timeline, for: token) else {
                throw ToolFailure.problem("A newer copy is on the clipboard. Recall this slot again to replace it.")
            }
            AudioClipboard.shared.reference.activeSlot = item
            switch action {
            case .recall, .play, .reveal: break
            case .paste:
                if case .project(let session) = target, let insertion { session.pasteRange(at: insertion) }
                else { target.perform(.paste) }
            case .mix:
                if case .project(let session) = target, let insertion { session.mixSlot(value.audio, name: item.name, at: insertion) }
                else { target.perform(.mixClipboard) }
            case .replace: target.perform(.replaceClipboard)
            case .overwrite: target.perform(.overwriteClipboard)
            }
            close()
        }
    }

    func stop() {
        clock?.cancel()
        clock = nil
        audition.player.stop()
        playing = false
    }

    func waitForOperation() async { await task?.value }

    func close() { task?.cancel(); stop() }
}

extension TimelineSession {
    /// Mixing a saved clipboard into a project adds a separate editable
    /// track. All existing regions retain their start times.
    func mixSlot(_ audio: AudioClip, name: String, at: Int) {
        guard editingAvailable, !captureStarting else { return }
        let rate = rate, stamp = revision
        busy = true
        operation = Task { [weak self] in
            defer { self?.busy = false; self?.operation = nil }
            do {
                let material = try await TimelineClipboard.converting(audio, to: rate)
                try Task.checkCancellation()
                guard let self, revision == stamp, documentAllowsEdits(),
                      let (id, converted) = material.media.first, at <= Int.max - converted.frameCount else { return }
                let region = TimelineRegion(asset: id, name: name, start: at, source: 0..<converted.frameCount)
                let track = TimelineTrack(name: name, regions: [region], format: converted.channelCount == 1 ? .mono :
                                          (converted.channelCount == 2 ? .stereo : nil))
                var next = project
                next.assets[id] = converted
                next.tracks.append(track)
                if commit(next, action: "Mix Clipboard") {
                    selectedTracks = [track.id]
                    selection = at..<region.end
                    requestTrackFocus(track.id)
                }
            } catch is CancellationError {} catch { self?.errorMessage = error.localizedDescription }
        }
    }
}
