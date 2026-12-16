import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class SpatialMixWindow: NSWindowController, NSWindowDelegate {
    private static var active: SpatialMixWindow?
    private let model = SpatialMixControls()

    static func show() {
        if let active { active.showWindow(nil); return }
        let controller = SpatialMixWindow()
        active = controller
        controller.showWindow(nil)
    }

    private init() {
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpatialMixView(model: model)))
        window.title = "Spatial Audio Mix"
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 540, height: 380))
        window.contentMinSize = NSSize(width: 460, height: 335)
        window.center()
        super.init(window: window)
        window.delegate = self
    }
    required init?(coder: NSCoder) { nil }
    func windowWillClose(_ notification: Notification) { model.close(); Self.active = nil }
}

@MainActor @Observable final class SpatialMixControls {
    var source: URL?
    var style = SpatialMixStyle.cinematic
    var intensity = 1.0
    var part = SpatialMixPart.enhanced
    let job = ToolWork()
    private let player = AudioTransport()
    private(set) var playing = false
    private var startFrame = 0
    private var cached: (part: SpatialMixPart, clip: AudioClip)?
    @ObservationIgnored private var playbackCheck: Task<Void, Never>?
    private var closed = false

    init() { job.title = "Spatial Audio Mix" }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie] + [UTType(filenameExtension: "qta")].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            guard response == .OK, let source = panel.url, let self, !self.closed else { return }
            reset()
            self.source = source
        }
    }

    func reset(keepPosition: Bool = false) {
        stop(keepPosition: keepPosition)
        cached = nil
        job.outputs = []
    }

    func stop(keepPosition: Bool = false) {
        // Carry the listening frame forward when switching auditions so alternate renders can be
        // heard at the same point.
        if playing, keepPosition { startFrame = player.currentFrame }
        else if !keepPosition { startFrame = 0 }
        playing = false
        playbackCheck?.cancel()
        playbackCheck = nil
        player.stop()
    }

    func close() { closed = true; job.cancel(); stop() }

    private func selectedAudio() async throws -> AudioClip {
        if let cached, cached.part == part { return cached.clip }
        guard let source else { throw AudioEditError.invalidParameter }
        let clip = try await SpatialAudioMix.render(source, style: style, intensity: intensity, part: part)
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        cached = (part, clip)
        return clip
    }

    func audition() {
        job.run(count: 1) { work in
            work.activity = "Preparing " + self.part.rawValue.lowercased()
            let clip = try await self.selectedAudio()
            let start = self.startFrame < clip.frameCount ? self.startFrame : 0
            try self.player.start(clip, at: start, rate: 1, until: clip.frameCount)
            self.playing = true
            self.watchPlayback()
        }
    }

    private func watchPlayback() {
        playbackCheck = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                if !player.isRunning { stop(); return }
            }
        }
    }

    func export() {
        guard let source else { return }
        let style = style, part = part, strength = intensity
        let prepared = cached?.part == part ? cached?.clip : nil
        let name = source.deletingPathExtension().lastPathComponent + " – " + part.rawValue
        ExportAudioPanel.choose(name: name) { [weak self] url, settings in
            guard let self, !closed else { return }
            job.run(count: 1, destination: url) { work in
                work.activity = "Exporting " + part.rawValue.lowercased()
                try SpatialAudioMix.validateExport(source: source, destination: url)
                let clip: AudioClip
                if let prepared { clip = prepared }
                else { clip = try await SpatialAudioMix.render(source, style: style, intensity: strength, part: part) }
                try await AudioExport.write(clip, url: url, codec: settings.encoding, settings: settings)
                work.outputs = [.init(text: url.lastPathComponent, file: url)]
            }
        }
    }

    func openTracks() {
        guard let source else { return }
        let style = style, intensity = intensity
        job.run(count: 3) { work in
            work.activity = "Reading original stereo"
            let original = try await SpatialAudioMix.render(source, style: style, intensity: intensity, part: .original)
            work.completed = 1; work.activity = "Extracting foreground speech"
            let speech = try await SpatialAudioMix.render(source, style: style, intensity: intensity, part: .speech)
            work.completed = 2; work.activity = "Extracting background ambience"
            let ambience = try await SpatialAudioMix.render(source, style: style, intensity: intensity, part: .ambience)
            let project = try SpatialAudioMix.alignedProject(original: original, speech: speech, ambience: ambience)
            try Task.checkCancellation()
            let doc = TimelineDocument()
            doc.fileType = SoundDocument.projectType
            doc.displayName = source.deletingPathExtension().lastPathComponent + " – Spatial Audio"
            doc.makeWindowControllers()
            guard let session = doc.session, session.commit(project, action: "Import Spatial Audio Stems") else {
                doc.close()
                throw ToolFailure.problem("The spatial audio tracks could not be opened.")
            }
            NSDocumentController.shared.addDocument(doc)
            doc.showWindows()
            work.completed = 3
            work.outputs = [.init(text: "Opened three aligned tracks with the original muted.")]
        }
    }
}

struct SpatialMixView: View {
    @Bindable var model: SpatialMixControls
    @State private var drafts = ProcessingDrafts()
    private let strength = EffectParameter("spatial.strength", "Mix strength (%)", 0...100, 100)

    private var strengthApplies: Bool { model.part == .enhanced || model.part == .removed }
    private var intensity: Binding<Double> {
        Binding(get: { model.intensity }, set: {
            drafts.clearAll()
            model.intensity = $0
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("Recording")
                    HStack {
                        Button("Choose Recording…") { model.choose() }
                        Text(model.source?.lastPathComponent ?? "No file selected")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("Mix style")
                    Picker("Mix style", selection: $model.style) {
                        ForEach(SpatialMixStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("Strength (%)")
                    HStack {
                        Slider(value: intensity, in: 0...1, step: 0.05) { Text("Mix strength") }
                            .labelsHidden()
                            .accessibilityValue(model.intensity.formatted(.percent))
                        ProcessingNumber(parameter: strength, value: Binding(
                            get: { model.intensity * 100 }, set: { intensity.wrappedValue = $0 / 100 }
                        ), drafts: drafts, step: nil, identifier: "processing.spatial.strength")
                        .labelsHidden()
                        ParameterReset(label: strength.label, id: strength.id, changed: !drafts.valid || model.intensity != 1) {
                            intensity.wrappedValue = 1
                        }
                    }.disabled(!strengthApplies)
                }
                if !drafts.valid {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        EffectDependencyWarning(text: strength.inputHint).font(.callout)
                    }
                }
                GridRow {
                    Text("Output")
                    Picker("Output to audition or export", selection: $model.part) {
                        ForEach(SpatialMixPart.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
            }.disabled(model.job.running)
            Text("Choose a spatial recording with Audio Mix metadata. Removed Audio plays the difference between the original and adjusted mix.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Audition") { model.audition() }
                    .disabled(!drafts.valid || model.source == nil || model.job.running || model.playing)
                Button("Stop") { model.stop(keepPosition: true) }.disabled(!model.playing)
                Spacer()
                Button("Export Output…") { model.export() }
                    .disabled(!drafts.valid || model.source == nil || model.job.running)
            }
            Divider()
            Button("Open Original and Stems as Tracks") { model.openTracks() }
                .disabled(model.source == nil || model.job.running)
            ToolResults(job: model.job)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: 680, alignment: .topLeading)
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 335, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.part) {
            if !strengthApplies { drafts.clearAll() }
            model.reset(keepPosition: true)
        }
        .onChange(of: drafts.valid) { if !drafts.valid { model.stop(keepPosition: true) } }
        .onChange(of: model.style) { model.reset(keepPosition: true) }
        .onChange(of: model.intensity) { model.reset(keepPosition: true) }
        .shortcutScope("Spatial Audio Mix")
    }
}
