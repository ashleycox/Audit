import AVKit
import SwiftUI
import UniformTypeIdentifiers

extension AnalysisSource {
    var pictureFrame: Int { timeline?.currentPosition() ?? waveform?.audiblePosition ?? 0 }
    var clock: ProgrammeTimecode {
        timeline?.project.programmeClock ?? waveform?.programmeClock ?? ProgrammeTimecode()
    }

    func readTimecode(_ label: String) {
        let fields = label.split(whereSeparator: { $0 == ":" || $0 == ";" })
        guard fields.count == 4 else { return }
        let units = [" hours", " minutes", " seconds", " frames"]
        let text = zip(fields, units).map { String($0) + $1 }.joined(separator: ", ")
        (timeline?.speech ?? waveform?.speech)?.speak(text)
    }

    func pictureCommand(_ command: EditorCommand) {
        guard ready else { return }
        if let timeline, timeline.canPerform(command) { timeline.perform(command) }
        else if let waveform, waveform.canPerform(command) { waveform.perform(command) }
    }
}

@MainActor final class TimecodeWindows: NSObject, NSWindowDelegate {
    private static let owner = TimecodeWindows()
    private var windows = [ObjectIdentifier: NSWindow]()

    static func show(_ document: NSDocument) {
        let id = ObjectIdentifier(document)
        if let window = owner.windows[id] { window.makeKeyAndOrderFront(nil); return }
        let panel = NSPanel()
        panel.isReleasedWhenClosed = false
        panel.title = TimecodeView.title
        panel.identifier = NSUserInterfaceItemIdentifier("AUdit.Surface." + TimecodeView.title)
        panel.styleMask = [.closable, .titled, .resizable]
        panel.isFloatingPanel = true
        panel.contentViewController = ShortcutSurface.hosting(TimecodeView(source: AnalysisSource(document: document)))
        RelatedDocumentWindows.shared.attach(panel, to: document, title: TimecodeView.title)
        panel.delegate = owner
        owner.windows[id] = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    static func close(_ document: NSDocument) { owner.windows.removeValue(forKey: ObjectIdentifier(document))?.close() }
    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== panel }
        panel.contentViewController = nil
    }
}

private struct PictureMonitor: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        view.setAccessibilityLabel("Muted video reference")
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

struct TimecodeView: View {
    static let title = "Timecode and Video Reference"
    static let targets = Set([
        ("rate", "Frame rate"), ("save", "Set Clock"), ("broadcast", "Use Broadcast Time"),
        ("go", "Go"), ("back", "Previous Frame"), ("forward", "Next Frame"),
        ("read", "Read Timecode"), ("video", "Open Video…"), ("unload", "Remove Video"),
        ("play", "Play"), ("stop", "Stop"), ("start", "Mark Start"), ("finish", "Mark Finish")
    ].map { ShortcutTarget(kind: "control", context: title, name: "picture." + $0.0, action: "Activate", label: $0.1) })
        .union(["origin": "Audio start", "videoOrigin": "Video start", "target": "Go to timecode"].map {
            ShortcutTarget(kind: "control", context: title, name: "picture." + $0.key, action: "Focus", label: $0.value)
        })

    let source: AnalysisSource
    @State private var rate: ProgrammeTimecode.Rate
    @State private var origin: String
    @State private var videoOrigin: String
    @State private var target: String
    @State private var current: String
    @State private var status = ""
    @State private var player: AVPlayer?
    @State private var duration = 0.0
    @State private var videoName = ""
    @State private var loading: Task<Void, Never>?
    @State private var inMovie = false

    init(source: AnalysisSource) {
        self.source = source
        let clock = source.clock
        _rate = State(initialValue: clock.rate)
        _origin = State(initialValue: clock.rate.string(clock.origin))
        _videoOrigin = State(initialValue: clock.rate.string(clock.videoOrigin))
        let now = (try? clock.string(sample: source.pictureFrame, clock: source.rate)) ?? clock.rate.string(0)
        _target = State(initialValue: now)
        _current = State(initialValue: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(current).font(.system(size: 30, weight: .medium, design: .monospaced))
                    .accessibilityLabel("Playhead timecode").accessibilityValue(current)
                Text(source.clock.rate.rawValue + " fps").foregroundStyle(.secondary)
                Spacer()
                Button("Read Timecode") { source.readTimecode(current) }.accessibilityIdentifier("picture.read")
            }
            HStack {
                Picker("Frame rate", selection: $rate) {
                    ForEach(ProgrammeTimecode.Rate.allCases, id: \.self) { Text($0.rawValue) }
                }.accessibilityIdentifier("picture.rate")
                Button("Use Broadcast Time") { broadcast() }
                    .disabled(broadcastSample == nil).accessibilityIdentifier("picture.broadcast")
                Button("Set Clock") { setClock() }.accessibilityIdentifier("picture.save")
            }
            HStack {
                Text("Audio start")
                TextField("Audio start", text: $origin).shortcutField("picture.origin")
                Text("Video start")
                TextField("Video start", text: $videoOrigin).shortcutField("picture.videoOrigin")
            }.monospacedDigit()
            HStack {
                TextField("Go to timecode", text: $target).monospacedDigit().shortcutField("picture.target")
                Button("Go") { seek(0) }.accessibilityIdentifier("picture.go")
                Button("Previous Frame") { seek(-1) }.accessibilityIdentifier("picture.back")
                Button("Next Frame") { seek(1) }.accessibilityIdentifier("picture.forward")
            }
            HStack {
                Button("Play") { source.pictureCommand(.play) }.accessibilityIdentifier("picture.play")
                Button("Stop") { source.stop() }.accessibilityIdentifier("picture.stop")
                Button("Mark Start") { source.pictureCommand(.markStart) }.accessibilityIdentifier("picture.start")
                Button("Mark Finish") { source.pictureCommand(.markFinish) }.accessibilityIdentifier("picture.finish")
                Spacer()
                Button("Open Video…") { open() }.disabled(loading != nil).accessibilityIdentifier("picture.video")
                Button("Remove Video") { remove() }.disabled(player == nil).accessibilityIdentifier("picture.unload")
            }
            if let player {
                ZStack {
                    PictureMonitor(player: player).opacity(inMovie ? 1 : 0)
                    if !inMovie { Text("Outside video range") }
                }.frame(minHeight: 180, idealHeight: 310)
                Text(videoName + " · Muted").lineLimit(1).truncationMode(.middle)
            }
            Text(status.isEmpty ? "Use two digits per field. DF uses a semicolon before the frame number." : status)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(minWidth: 590, idealWidth: 630)
        .disabled(!source.ready)
        .shortcutScope(Self.title)
        .onChange(of: rate) { old, new in
            // Convert the labels through elapsed time so changing the rate
            // preserves a valid origin even across drop-frame boundaries.
            func converted(_ text: String) -> String {
                guard let index = try? old.parse(text) else { return text }
                let seconds = Double(index * old.denominator) / Double(old.numerator)
                return new.string(Int((seconds * Double(new.numerator) / Double(new.denominator)).rounded()))
            }
            origin = converted(origin)
            videoOrigin = converted(videoOrigin)
        }
        .task {
            while !Task.isCancelled {
                synchronize()
                do { try await Task.sleep(for: .milliseconds(33)) } catch { break }
            }
        }
        .onDisappear { remove() }
    }

    private var broadcastSample: Int? {
        guard let metadata = source.waveform?.clip.sourceFormat,
              let value = metadata.broadcastReference ?? metadata.xmlReference else { return nil }
        return Int(exactly: value)
    }

    private func broadcast() {
        guard let sample = broadcastSample else { return }
        do {
            origin = rate.string(try rate.index(sample: sample, rate: source.rate))
            status = "Broadcast start rounded down to its picture frame. Choose Set Clock to use it."
        } catch { status = error.localizedDescription }
    }

    private func setClock() {
        do {
            let settings = try ProgrammeTimecode(rate: rate, origin: rate.parse(origin), videoOrigin: rate.parse(videoOrigin))
            if let timeline = source.timeline, timeline.project.programmeClock != settings {
                var project = timeline.project
                project.programmeClock = settings
                guard timeline.commit(project, action: "Set Timecode Clock") else { throw AudioEditError.invalidParameter }
            } else { source.waveform?.programmeClock = settings }
            target = try settings.string(sample: source.pictureFrame, clock: source.rate)
            status = source.timeline == nil ? "Clock set for this window." : "Save the project to keep both start times."
            synchronize(force: true)
        } catch { status = error.localizedDescription }
    }

    private func seek(_ delta: Int) {
        do {
            let clock = source.clock
            let position: Int
            if delta == 0 { position = try clock.sample(target, clock: source.rate) }
            else {
                let frame = try clock.rate.index(sample: source.pictureFrame, rate: source.rate)
                position = try clock.rate.firstSample(max(0, frame + delta), rate: source.rate)
            }
            guard position <= source.duration else { throw ToolFailure.problem("The requested time is beyond the end of this sound.") }
            source.stop()
            source.seek(position)
            status = "Audio sample " + String(position)
            synchronize(force: true)
        } catch { status = error.localizedDescription }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            loading = Task {
                defer { loading = nil }
                do {
                    let movie = AVURLAsset(url: url)
                    let tracks = try await movie.loadTracks(withMediaType: .video)
                    let seconds = try await movie.load(.duration).seconds
                    guard !tracks.isEmpty, seconds.isFinite, seconds > 0 else {
                        throw ToolFailure.problem("Choose a movie with a video track and a finite duration.")
                    }
                    try Task.checkCancellation()
                    player?.pause()
                    let next = AVPlayer(playerItem: AVPlayerItem(asset: movie))
                    next.isMuted = true
                    next.volume = 0
                    duration = seconds
                    videoName = url.lastPathComponent
                    player = next
                    status = "The video is a local reference. Its picture and sound are excluded from export."
                    synchronize(force: true)
                } catch { if !Task.isCancelled { status = error.localizedDescription } }
            }
        }
    }

    private func remove() {
        loading?.cancel()
        player?.pause()
        player = nil
        duration = 0
        videoName = ""
        status = ""
    }

    /// The audio transport is always the master. Seek the muted movie after
    /// discontinuities. Between jumps let AVPlayer advance on its own clock.
    private func synchronize(force: Bool = false) {
        let clock = source.clock, frame = source.pictureFrame
        if let label = try? clock.string(sample: frame, clock: source.rate), label != current { current = label }
        guard let player else { return }
        let position = clock.movieTime(sample: frame, clock: source.rate)
        inMovie = position >= 0 && position < duration
        guard inMovie else { player.pause(); return }
        if let error = player.currentItem?.error { status = error.localizedDescription; return }
        let velocity = source.timeline.map { $0.playing ? $0.speed : 0 } ?? source.waveform?.pictureSpeed ?? 0
        let desired = (0.25...2).contains(velocity) ? Float(velocity) : 0
        let delta = abs(player.currentTime().seconds - position)
        if force || delta > (desired == 0 ? 0.0001 : 0.075) {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600000), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if desired != player.rate { player.rate = desired }
    }
}
