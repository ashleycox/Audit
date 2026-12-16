import SwiftUI
import AppKit

/// Resolve a clip exactly as Clip Settings does. Capture the revision so a
/// render can never be installed over an edit that arrived while it ran.
@MainActor struct ClipEditTarget {
    let session: TimelineSession
    let track: UUID
    let region: TimelineRegion
    let asset: AudioClip
    let revision: UUID
    var clip: AudioClip { asset.sliced(region.source) }

    init?(_ session: TimelineSession, at frame: Int) {
        guard case .ready(let target) = Self.resolve(session, at: frame) else { return nil }
        self = target
    }

    enum Resolution {
        case ready(ClipEditTarget)
        case unavailable(String)
    }

    private init(session: TimelineSession, track: UUID, region: TimelineRegion, asset: AudioClip) {
        self.session = session
        self.region = region
        self.track = track
        self.asset = asset
        revision = session.revision
    }

    /// Keep guidance and dispatch on the same focused lane, including when the
    /// keyboard focus differs from the set of tracks selected for range edits.
    static func resolve(_ session: TimelineSession, at frame: Int) -> Resolution {
        guard session.editingAvailable, !session.captureStarting else {
            return .unavailable("Finish the current project operation before editing a clip.")
        }
        guard let track = session.clipNavigationTrack() else { return .unavailable(CommandGuidance.track) }
        guard !track.locked else { return .unavailable(CommandGuidance.unlock(track)) }
        guard !track.regions.isEmpty else { return .unavailable("Import a recording into " + track.name + " or focus a track with a clip.") }
        guard let region = session.clipNavigation(.selectClipRange, at: frame, on: track.id)?.target else {
            return .unavailable("Put the playhead inside a clip on " + track.name + ".")
        }
        guard let audio = session.project.assets[region.asset] else {
            return .unavailable("Relink the recording for " + region.name + ".")
        }
        return .ready(Self(session: session, track: track.id, region: region, asset: audio))
    }

    func replace(with output: AudioClip, start: Int, action: String) throws {
        var project = session.project
        guard session.revision == revision, session.editingAvailable,
              let t = project.tracks.firstIndex(where: { $0.id == track && !$0.locked }),
              let r = project.tracks[t].regions.firstIndex(where: { $0.id == region.id }) else {
            throw TimelineFailure.invalid("The clip changed. Reopen the editor.")
        }
        var new = TimelineRegion(id: region.id, asset: UUID(), name: region.name, start: start, source: 0..<output.frameCount)
        new.gainDB = region.gainDB
        new.fadeIn = min(region.fadeIn, output.frameCount)
        new.fadeOut = min(region.fadeOut, output.frameCount - new.fadeIn)
        project.assets[new.asset] = output
        project.tracks[t].regions[r] = new
        project.tracks[t].regions.sort { $0.start < $1.start }
        guard session.commit(project, action: action) else { throw TimelineFailure.invalid("Could not install the corrected clip.") }
        session.selection = new.start..<new.end
        session.selectedRegion = new.id
        session.seek(new.start, announce: false)
    }
}

@MainActor @Observable final class TimingEditor {
    struct Reference: Identifiable {
        let id: UUID
        let title: String
        let audio: AudioClip
        let start: Int
    }
    let alignment: Bool
    let audio: AudioClip
    let waveform: EditorSession?
    let clip: ClipEditTarget?
    let preview: EditPreviewPlayer
    var title: String { alignment ? "Align Recording" : "Restore Speed" }
    var references = [Reference]()
    var referenceID: UUID?
    var reference: Reference? { references.first { $0.id == referenceID } }
    var channel = 0
    var otherChannel = 0
    var frequency = 3150.0
    var search = 1.0
    var interval = 5.0
    var invert = false
    var anchors = [TimingAnchor]()
    var speeds = [SpeedPoint]()
    private var measuredSummary = ""
    private(set) var page = 0
    private let pageSize = 200
    var lastPage: Int { max(0, speeds.count - 1) / pageSize }
    var visibleSpeeds: ArraySlice<SpeedPoint> {
        let start = min(page * pageSize, speeds.count)
        return speeds[start..<min(start + pageSize, speeds.count)]
    }

    // Keep SwiftUI's identity lookups and the accessibility tree bounded,
    // even when the measured trace has millions of entries.
    func showPage(_ number: Int) {
        page = min(lastPage, max(0, number))
        selected = visibleSpeeds.first?.id
        select()
    }

    private func insertionIndex(_ frame: Int) -> Int {
        var low = 0, high = speeds.count
        while low < high {
            let mid = low + (high - low) / 2
            if speeds[mid].frame < frame { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func findFrame() {
        guard !speeds.isEmpty, (0...Double(audio.frameCount)).contains(position) else {
            issue = "Enter a frame within the recording."
            return
        }
        issue = ""
        let frame = Int(position.rounded())
        var index = min(speeds.count - 1, insertionIndex(frame))
        if index > 0, frame - speeds[index - 1].frame <= speeds[index].frame - frame { index -= 1 }
        page = index / pageSize
        selected = speeds[index].id
        select()
    }

    func removeSelected() {
        if alignment {
            anchors.removeAll { $0.id == selected }
        } else if let index = visibleSpeeds.firstIndex(where: { $0.id == selected }) {
            speeds.remove(at: index)
            page = min(page, lastPage)
            measuredSummary = ""
        }
        selected = nil
        report = ""
    }
    var selected: UUID?
    var position = 0.0
    var value = 0.0
    var issue = ""
    var report = ""
    var task: Task<Void, Never>?
    var hasPoints: Bool { alignment ? anchors.contains(where: \.enabled) : !speeds.isEmpty }
    private let revision: UInt64?
    private let selection: Range<Int>

    init(command: EditorCommand, source: AudioClip, defaults: UserDefaults, waveform: EditorSession? = nil, clip: ClipEditTarget? = nil) {
        revision = waveform?.waveformRevision
        self.waveform = waveform
        self.clip = clip
        alignment = command == .alignRecording
        selection = waveform.flatMap { $0.selection.isEmpty ? nil : $0.selection } ?? 0..<source.frameCount
        audio = source.sliced(selection)
        preview = EditPreviewPlayer(defaults: defaults)
        value = alignment ? 0 : 100
        if let clip {
            for track in clip.session.project.tracks {
                for item in track.regions where item.id != clip.region.id {
                    guard let asset = clip.session.project.assets[item.asset] else { continue }
                    references.append(.init(id: item.id, title: track.name + " · " + item.name, audio: asset.sliced(item.source), start: item.start))
                }
            }
            referenceID = references.first?.id
        }
    }

    func show(defaults: UserDefaults) {
        AudioEditSheet.show(title, size: .init(width: 800, height: 555), defaults: defaults) {
            TimingEditorView(model: self, dismiss: $0)
        }
    }

    func clear() {
        preview.stop()
        anchors.removeAll()
        speeds.removeAll()
        measuredSummary = ""
        page = 0
        invert = false
        selected = nil
        issue = ""
        report = ""
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        issue = ""
        preview.stop()
        task = WorkingFolders.task(in: clip?.session.defaults ?? waveform?.defaults ?? .standard) { [self] in
            defer { task = nil }
            do { try await operation() }
            catch is CancellationError {}
            catch { issue = error.localizedDescription }
        }
    }

    func chooseReference() {
        let panel = NSOpenPanel()
        panel.title = "Choose Reference Recording"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run {
            let sound = try await Self.read(url, rate: self.audio.sampleRate)
            try Task.checkCancellation()
            self.clear()
            let id = UUID()
            self.references.append(.init(id: id, title: url.lastPathComponent, audio: sound, start: self.clip?.region.start ?? 0))
            self.referenceID = id
        }
    }

    @concurrent private static func read(_ url: URL, rate: Double) async throws -> AudioClip {
        let sound = try AudioFiles.read(url)
        return try sound.converted(toSampleRate: rate, channels: sound.channelCount)
    }

    func measure() {
        run { [self] in
            if alignment {
                guard let reference else { throw TimelineFailure.invalid("Choose a reference recording.") }
                let points = try await RecordingMatch.measure(audio, against: reference.audio, channel: channel,
                    referenceChannel: otherChannel, search: search, interval: interval)
                try Task.checkCancellation()
                clear()
                anchors = points
                let good = points.filter(\.enabled)
                invert = good.filter(\.inverted).count * 2 > good.count
                selected = points.first?.id
            } else {
                let curve = try await SpeedPoint.measure(audio, channel: channel, reference: frequency)
                let summary = await Self.speedReport(curve)
                try Task.checkCancellation()
                clear()
                measuredSummary = summary
                speeds = curve
                selected = curve.first?.id
            }
        }
    }

    var summary: String {
        if alignment {
            let active = anchors.filter(\.enabled)
            guard let first = active.first, let last = active.last else {
                return anchors.isEmpty ? "Choose a reference or enter matching frames." : "No reliable matches. Check the highlighted anchors."
            }
            let drift = (last.delay - first.delay) / max(1, last.target - first.target) * 1e6
            return "\(active.count) active · \(anchors.count - active.count) excluded · Drift \(drift.formatted(.number.precision(.fractionLength(2)))) ppm"
        }
        if speeds.isEmpty { return "Measure a reference tone or enter the transfer speed at each point." }
        if !measuredSummary.isEmpty { return "Before · " + measuredSummary }
        return speeds.count == 1 ? "1 speed point" : "\(speeds.count.formatted()) speed points"
    }

    @concurrent private static func speedReport(_ points: [SpeedPoint]) async -> String {
        let mean = points.reduce(0) { $0 + $1.percent } / Double(max(1, points.count))
        let rms = sqrt(points.reduce(0) { $0 + pow($1.percent - mean, 2) } / Double(max(1, points.count)))
        return String(format: "%.3f%% speed · %.4f%% RMS variation", mean, rms)
    }

    func select() {
        if let anchor = anchors.first(where: { $0.id == selected }) {
            position = anchor.source
            value = anchor.target
        } else if let speed = visibleSpeeds.first(where: { $0.id == selected }) {
            position = Double(speed.frame)
            value = speed.percent
        }
    }

    func setPoint(update: Bool) {
        guard (0...Double(audio.frameCount)).contains(position), value.isFinite else {
            issue = "Enter a frame within the recording."
            return
        }
        let id = (update ? selected : nil) ?? UUID()
        issue = ""
        report = ""
        if alignment {
            guard (0...Double(reference?.audio.frameCount ?? audio.frameCount)).contains(value) else {
                issue = "Enter a frame within the reference."
                return
            }
            anchors.removeAll { $0.id == id || $0.source == position }
            anchors.append(.init(id: id, source: position, target: value, inverted: invert))
            anchors.sort { $0.source < $1.source }
        } else {
            guard (25...400).contains(value) else { issue = "Enter a speed from 25 to 400 percent."; return }
            let frame = Int(position.rounded())
            if update, let old = visibleSpeeds.firstIndex(where: { $0.id == id }) {
                speeds.remove(at: old)
            }
            let index = insertionIndex(frame)
            let point = SpeedPoint(id: id, frame: frame, percent: value)
            if index < speeds.count && speeds[index].frame == frame { speeds[index] = point }
            else { speeds.insert(point, at: index) }
            page = index / pageSize
            measuredSummary = ""
        }
        selected = id
    }

    @concurrent private static func speedMap(_ points: [SpeedPoint], frames: Int) async throws -> TimingMap {
        try SpeedPoint.curve(points, frames: frames)
    }

    func process(apply: Bool, dismiss: @escaping () -> Void) {
        run { [self] in
            let map = try alignment ? TimingMap(anchors) : await Self.speedMap(speeds, frames: audio.frameCount)
            let base = (alignment ? reference?.start : nil) ?? clip?.region.start ?? 0
            // Preserve an early lead-in by moving the clip earlier when the
            // timeline allows it. Waveforms always begin at output frame zero.
            let origin = clip == nil ? 0 : max(-base, Int(map.target(0).rounded(.down)))
            let output = try await map.render(audio, inverted: alignment && invert, origin: origin)
            try Task.checkCancellation()
            if !apply {
                if !alignment {
                    if let after = try? await SpeedPoint.measure(output, channel: channel, reference: frequency) {
                        report = "After · " + (await Self.speedReport(after))
                    } else { report = "No continuous reference tone in the result." }
                }
                try Task.checkCancellation()
                preview.play(output)
                return
            }
            if let clip { try clip.replace(with: output, start: base + origin, action: title) }
            if let waveform {
                guard !waveform.isBusy, waveform.waveformRevision == revision, waveform.clip.frameCount >= selection.upperBound else { throw AudioEditError.invalidRange }
                let edited = try waveform.clip.replacing(selection, with: output, includingEndCue: true)
                waveform.change(to: edited, playhead: selection.lowerBound,
                                selected: selection.lowerBound..<(selection.lowerBound + output.frameCount), name: title)
            }
            dismiss()
        }
    }
}

struct TimingEditorView: View {
    @Bindable var model: TimingEditor
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(model.title).font(.title2.bold())
                    Spacer()
                    Text("\(model.audio.frameCount) frames · \(model.audio.channelCount) channels").foregroundStyle(.secondary)
                }
                HStack {
                    channels("Channel", count: model.audio.channelCount, selection: $model.channel)
                    if model.alignment {
                        Picker("Reference", selection: $model.referenceID) {
                            Text("None").tag(UUID?.none)
                            ForEach(model.references) { Text($0.title).tag(Optional($0.id)) }
                        }.onChange(of: model.referenceID) { model.otherChannel = 0; model.clear() }
                        Button("Choose File…") { model.chooseReference() }
                    } else {
                        number("Reference (Hz)", $model.frequency)
                        Spacer()
                        Button("Measure Tone") { model.measure() }
                    }
                }
                if model.alignment {
                    HStack {
                        channels("Reference channel", count: model.reference?.audio.channelCount ?? 1, selection: $model.otherChannel)
                        number("Search ± (s)", $model.search)
                        number("Interval (s)", $model.interval)
                        Spacer()
                        Button("Match Audio") { model.measure() }.disabled(model.reference == nil)
                    }
                }
                Text(model.summary).monospacedDigit()
                if !model.report.isEmpty { Text(model.report).monospacedDigit() }
                points
                if !model.alignment && model.lastPage > 0 {
                    HStack {
                        Button("Previous Page") { model.showPage(model.page - 1) }.disabled(model.page == 0)
                        Text("Page \(model.page + 1) of \(model.lastPage + 1)").monospacedDigit()
                        Button("Next Page") { model.showPage(model.page + 1) }.disabled(model.page == model.lastPage)
                        Spacer()
                        Button("Find Nearest Point") { model.findFrame() }
                    }
                }
                HStack {
                    number("Source frame", $model.position)
                    number(model.alignment ? "Reference frame" : "Speed (%)", $model.value)
                    Spacer()
                    Button("Add") { model.setPoint(update: false) }
                    Button("Update") { model.setPoint(update: true) }.disabled(model.selected == nil)
                    Button("Remove") { model.removeSelected() }.disabled(model.selected == nil)
                    Button("Clear") { model.clear() }.disabled(model.speeds.isEmpty && model.anchors.isEmpty)
                }
                HStack {
                    Button("Play Original") { model.preview.play(model.audio) }
                    Button("Play Corrected") { model.process(apply: false, dismiss: dismiss) }.disabled(!model.hasPoints)
                    if model.alignment {
                        Button("Play Reference") {
                            if let reference = model.reference { model.preview.play(reference.audio) }
                        }.disabled(model.reference == nil)
                        Toggle("Invert polarity", isOn: $model.invert)
                    }
                    Spacer()
                    Button("Stop") { model.preview.stop() }
                }
            }.disabled(model.task != nil)
            Divider()
            HStack {
                if model.task != nil { ProgressView().controlSize(.small) }
                Text(model.preview.issue ?? model.issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") { model.task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { model.process(apply: true, dismiss: dismiss) }
                    .disabled(!model.hasPoints || model.task != nil)
            }
        }.padding(18).onDisappear { model.preview.stop(); model.task?.cancel() }
    }

    private var points: some View {
        ScrollViewReader { reader in
            pointList.onChange(of: model.selected) {
                model.select()
                if let id = model.selected { reader.scrollTo(id) }
            }
        }
    }

    private var pointList: some View {
        List(selection: $model.selected) {
            if model.alignment {
                ForEach($model.anchors) { $anchor in
                    HStack {
                        Toggle("Use", isOn: $anchor.enabled)
                        Text("Frame \(anchor.source.formatted()) → \(anchor.target.formatted())")
                        Spacer()
                        Text("\(anchor.delay.formatted()) frames")
                        Text(anchor.inverted ? "Inverted" : "Normal")
                        Text(anchor.confidence.formatted(.percent.precision(.fractionLength(1))))
                        if anchor.confidence < 0.55 || !anchor.enabled {
                            Label("Check", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }.tag(anchor.id)
                }
            } else {
                ForEach(model.visibleSpeeds) { speed in
                    HStack {
                        Text("Frame \(speed.frame)")
                        Spacer()
                        Text("\(speed.percent.formatted(.number.precision(.fractionLength(4))))%")
                    }.tag(speed.id)
                }
            }
        }.monospacedDigit().accessibilityLabel(model.alignment ? "Alignment anchors" : "Speed points")
            .frame(minHeight: 140)
    }

    private func number(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            TextField(title, value: value, format: .number.grouping(.never).precision(.fractionLength(0...6)))
                .frame(width: 98).shortcutField(title)
        }
    }

    private func channels(_ label: String, count: Int, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(0..<count, id: \.self) { Text(String($0 + 1)) }
        }.fixedSize()
    }
}
