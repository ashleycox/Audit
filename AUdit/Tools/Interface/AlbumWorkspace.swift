import AppKit
import Observation

@MainActor @Observable final class AlbumWorkspace {
    let source: AnalysisSource
    let job: ToolWork
    let player: AuditionPlayback
    private(set) var original: AudioClip?
    private(set) var working: AudioClip?
    private var revision: UUID?
    var tracks = [AlbumSequence.Track]() { didSet { invalidateReference() } }
    var selected: UUID? { didSet { if selected != oldValue { invalidateReference() } } }
    var title = "Album"
    var artist = ""
    var threshold = -45.0
    var quiet = 2.0
    var context = 2.0
    var tone = 3150.0
    var channel = 1
    var compensate = false { didSet { invalidateReference() } }
    var includeArchive = false
    var splitTracks = true
    var listening: AudioEncoding? = .aac
    var referenceFrame = 0 { didSet { invalidateReference() } }
    private(set) var speed: (ratio: Double, text: String)?
    private(set) var comparison: [AudioClip] = []
    private(set) var referenceName = ""
    var status = ""
    private var comparing = false

    init(document: NSDocument, job: ToolWork, player: AuditionPlayback = .init()) {
        source = AnalysisSource(document: document)
        self.job = job
        self.player = player
    }

    var index: Int? { tracks.firstIndex { $0.id == selected } }
    var current: Bool { source.ready && source.revision == revision }
    var draft: AlbumSequence? {
        guard let working else { return nil }
        var sequence = AlbumSequence(source: working, tracks: tracks)
        sequence.speedRatio = compensate ? speed?.ratio ?? 1 : 1
        sequence.measurement = speed?.text
        return sequence
    }

    var review: SequenceReview? {
        guard let draft else { return nil }
        return SequenceReview(tracks: draft.tracks, rate: draft.source.sampleRate,
                              destination: .album(separate: splitTracks, listening: listening), ratio: draft.speedRatio)
    }

    func refresh() {
        guard source.ready, !job.running else { return }
        let id = source.revision
        let names = source.timeline?.project.namedRanges ?? source.waveform?.clip.namedRanges ?? []
        job.run(count: 1) { [self] work in
            work.activity = "Reading source"
            let clip = try await source.snapshot(track: nil, channel: nil)
            try Task.checkCancellation()
            guard id == source.revision else { throw ToolFailure.problem("Audio changed. Refresh again.") }
            if let original {
                guard original.sampleRate == clip.sampleRate, original.channelCount == clip.channelCount else {
                    throw ToolFailure.problem("The format changed. Open a new album window for this recording.")
                }
            } else {
                original = clip
            }
            let keep = working?.frameCount == clip.frameCount
            working = clip
            revision = id
            if !keep { replaceTracks(AlbumSequence(source: clip, ranges: names).tracks) }
            invalidateReference()
            status = keep ? "Updated the working audio. The original transfer and track list are unchanged." :
                "Loaded \(tracks.count) tracks. Refresh after editing to use the new audio."
        }
    }

    private func replaceTracks(_ next: [AlbumSequence.Track]) {
        tracks = next
        selected = tracks.first?.id
    }

    func measure() {
        guard current, let draft else { return }
        let span = source.selection, tone = tone, input = channel
        job.run(count: 1) { [self] work in
            work.activity = "Measuring steady speed, wow and flutter"
            let result = try await draft.measure(span, reference: tone, channel: input - 1)
            try Task.checkCancellation()
            speed = result
            compensate = false
            status = "Measurement complete. Check the result before enabling steady speed correction."
        }
    }

    func detect() {
        guard let draft else { return }
        let level = threshold, seconds = quiet
        job.run(count: 1) { [self] work in
            work.activity = "Finding track boundaries"
            let next = try await draft.detect(threshold: level, seconds: seconds)
            try Task.checkCancellation()
            replaceTracks(next)
            status = "Detected \(next.count) tracks. All source frames retained."
        }
    }

    func importTrackList(_ url: URL) {
        guard let working else { return }
        job.run(count: 1) { [self] work in
            work.activity = "Reading titles and times"
            let next = try await AlbumExchange.load(url, source: working)
            try Task.checkCancellation()
            replaceTracks(next)
            status = "Opened \(next.count) titles against this source."
        }
    }

    func adjust(_ direction: Int) {
        guard let index, tracks.indices.contains(index + direction) else { return }
        tracks.swapAt(index, index + direction)
    }

    func setMarkedRange(add: Bool) {
        guard current, !source.selection.isEmpty else { return }
        if add {
            let item = AlbumSequence.Track(title: "Track \(tracks.count + 1)", range: source.selection)
            tracks.append(item)
            selected = item.id
        } else if let index { tracks[index].range = source.selection }
    }

    func remove() {
        guard let index, tracks.count > 1 else { return }
        tracks.remove(at: index)
        selected = tracks[min(index, tracks.count - 1)].id
    }

    func preview(joins: Bool, selectedJoin: Bool = false) {
        guard let draft, let index else { return }
        let seconds = context
        job.run(count: 1) { [self] work in
            work.activity = "Preparing audition"
            let side = try await draft.assemble()
            let audio: AudioClip
            if selectedJoin {
                let check = SequenceReview(tracks: draft.tracks, rate: side.audio.sampleRate,
                                           destination: .album(separate: false, listening: nil), actual: side.titles)
                audio = try side.audio.sliced(check.transition(after: index, seconds: seconds))
            } else {
                audio = try joins ? await side.transitions(seconds: seconds) : side.audio.sliced(side.titles[index].frames)
            }
            try Task.checkCancellation()
            try play(audio)
            status = selectedJoin ? "Playing the join after " + side.titles[index].name
                : joins ? "Playing transitions in album order." : "Playing " + side.titles[index].name
        }
    }

    func loadReference(_ url: URL) {
        guard let draft, let index else { return }
        let start = referenceFrame
        job.run(count: 1) { [self] work in
            work.activity = "Aligning reference and matching levels"
            let side = try await draft.assemble()
            let pair = try await side.referencePair(url, index: index, start: start)
            try Task.checkCancellation()
            stop()
            comparison = pair
            referenceName = url.lastPathComponent
            status = "Matched \(pair[0].frameCount) frames for listening only."
        }
    }

    func compare(_ i: Int) {
        guard comparison.indices.contains(i) else { return }
        do {
            try play(comparison[i], continuing: true)
            status = i == 0 ? "Playing master." : "Playing reference."
        } catch { status = error.localizedDescription }
    }

    private func play(_ audio: AudioClip, continuing: Bool = false) throws {
        let owner: AnyObject
        if let waveform = source.waveform { owner = waveform }
        else if let timeline = source.timeline { owner = timeline }
        else { throw ToolFailure.problem("The source document closed.") }
        // A transitions preview has a different clock. Carry the position
        // only when switching between two versions of this same passage.
        let time = continuing && comparing ? player.position : nil
        comparing = continuing
        source.stop()
        try EditAuditions.shared.start(audio, with: player, for: owner, continuingAt: time)
    }

    func stop() {
        EditAuditions.shared.stop(using: player)
        comparing = false
        if status.hasPrefix("Playing ") { status = "Stopped." }
    }

    private func invalidateReference() {
        stop()
        comparison = []
        referenceName = ""
    }

    func deliver(_ folder: URL) {
        // Revalidate when the asynchronous destination panel closes.
        guard current, let draft else {
            status = "Refresh the edited audio before saving the album."
            return
        }
        let defaults = source.timeline?.defaults ?? source.waveform?.defaults ?? .standard
        let specs = Dictionary(uniqueKeysWithValues: AudioEncoding.allCases.map { ($0, DeliverySpecification.saved(for: $0, in: defaults)) })
        let delivery = AlbumSequence.Delivery(title: title, archive: includeArchive ? original : nil,
                                              listening: listening, separateTracks: splitTracks, specifications: specs, artist: artist)
        job.run(count: 1) { [self] work in
            work.activity = "Writing and checking the album"
            let result = try await delivery.write(draft, to: folder)
            status = result.warnings == 0 ? "Delivery verified." : "\(result.warnings) delivery findings. Read Delivery.txt."
            work.outputs = [.init(text: result.url.lastPathComponent, file: result.url)]
            (source.waveform?.speech ?? source.timeline?.speech)?.speak(status)
        }
    }

    func close() { job.cancel(); stop() }
}
