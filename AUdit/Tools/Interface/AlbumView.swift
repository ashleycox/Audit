import SwiftUI
import UniformTypeIdentifiers

struct AlbumView: View {
    @Bindable var model: AlbumWorkspace
    enum Page: String, CaseIterable { case tracks = "Tracks", checks = "Checks", transfer = "Transfer", reference = "Reference", delivery = "Delivery" }
    @State var page = Page.tracks
    @State private var replaceList = false
    nonisolated static let scope = "Album and Transfer"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Album name", text: $model.title).accessibilityIdentifier("album.name")
                Button("Refresh Edited Audio") { model.refresh() }
                    .disabled(!model.source.ready).accessibilityIdentifier("album.refresh")
            }.disabled(model.job.running)
            if let audio = model.working {
                Text("\(audio.frameCount) frames · \(audio.sampleRate.formatted()) Hz · \(audio.channelCount == 1 ? "1 channel" : "\(audio.channelCount) channels")")
                    .foregroundStyle(.secondary)
                if !model.current {
                    Label("The source changed. Refresh to use the new audio.", systemImage: "exclamationmark.triangle")
                }
                if let review = model.review {
                    SequenceOrderList(review: review, selected: $model.selected)
                        .frame(minHeight: 105).accessibilityLabel("Album order").accessibilityIdentifier("album.order")
                        .disabled(model.job.running)
                }
                Picker("Section", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).accessibilityIdentifier("album.page." + $0.rawValue) }
                }.pickerStyle(.segmented).accessibilityIdentifier("album.page")
                VStack(alignment: .leading, spacing: 8) {
                    switch page {
                    case .tracks: tracks
                    case .checks: checks
                    case .transfer: transfer
                    case .reference: reference
                    case .delivery: delivery
                    }
                }.disabled(model.job.running)
            }
            if !model.status.isEmpty {
                Text(model.status).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            ToolResults(job: model.job)
            HStack {
                Button("Play Track") { model.preview(joins: false) }
                    .disabled(model.index == nil || model.job.running).accessibilityIdentifier("album.play")
                Button("Play Transitions") { model.preview(joins: true) }
                    .disabled(model.tracks.count < 2 || model.index == nil || model.job.running)
                    .accessibilityIdentifier("album.transitions")
                Button("Stop") { model.stop() }.accessibilityIdentifier("album.stop")
                Spacer()
                Text("Context (s)")
                TextField("Context seconds", value: $model.context, format: .number)
                    .frame(width: 54).accessibilityIdentifier("album.context")
            }
        }.padding(16).frame(minWidth: 570, minHeight: 552)
            .background(Color(nsColor: .windowBackgroundColor))
            .shortcutScope(Self.scope)
            .onAppear { if model.working == nil { model.refresh() } }
            .confirmationDialog("Replace the current track list?", isPresented: $replaceList) {
                Button("Detect Tracks", role: .destructive) { model.detect() }
            } message: { Text("This replaces names, gains, boundaries and gaps in the album draft.") }
    }

    /// Bind to the selected track identity. A field editor can finish after
    /// a reorder or removal and must never change the newly selected row.
    private func field<T>(_ track: AlbumSequence.Track, _ key: WritableKeyPath<AlbumSequence.Track, T>) -> Binding<T> {
        Binding(get: { model.tracks.first(where: { $0.id == track.id })?[keyPath: key] ?? track[keyPath: key] },
                set: { value in
                    if let index = model.tracks.firstIndex(where: { $0.id == track.id }) { model.tracks[index][keyPath: key] = value }
                })
    }

    @ViewBuilder private var tracks: some View {
        if let i = model.index {
            let row = model.tracks[i]
            HStack {
                Text("Title")
                TextField("Track title", text: field(row, \.title)).accessibilityIdentifier("album.title")
                Button("Move Up") { model.adjust(-1) }.disabled(i == 0).accessibilityIdentifier("album.up")
                Button("Move Down") { model.adjust(1) }.disabled(i + 1 == model.tracks.count).accessibilityIdentifier("album.down")
                Button("Remove") { model.remove() }.disabled(model.tracks.count == 1).accessibilityIdentifier("album.remove")
            }
            HStack {
                Text("Gap after (frames)")
                TextField("Gap after in frames", value: field(row, \.gap), format: .number.grouping(.never))
                    .accessibilityIdentifier("album.gap")
                Text("Gain (dB)")
                TextField("Track gain in dB", value: field(row, \.gain), format: .number).accessibilityIdentifier("album.gain")
            }
        }
        HStack {
            Button("Add Selection") { model.setMarkedRange(add: true) }
                .disabled(!model.current || model.source.selection.isEmpty).accessibilityIdentifier("album.add")
            Button("Use Selection") { model.setMarkedRange(add: false) }
                .disabled(!model.current || model.index == nil || model.source.selection.isEmpty)
                .accessibilityIdentifier("album.replace")
            Button("Import CUE or Labels…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [UTType(filenameExtension: "cue") ?? .plainText, .plainText]
                panel.prompt = "Replace Track List"
                panel.begin { if $0 == .OK, let url = panel.url { model.importTrackList(url) } }
            }.accessibilityIdentifier("album.import")
        }
        Text("Named ranges take priority over markers. Import replaces the draft list.")
            .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private var checks: some View {
        if let index = model.index, let review = model.review {
            let track = model.tracks[index]
            HStack {
                Text("ISRC")
                TextField("ISRC", text: field(track, \.isrc)).accessibilityIdentifier("album.isrc")
                Button("Play Next Join") { model.preview(joins: false, selectedJoin: true) }
                    .disabled(index + 1 >= model.tracks.count).accessibilityIdentifier("album.join")
            }
            if model.splitTracks {
                HStack {
                    Text("Output name")
                    TextField("Automatic", text: field(track, \.filename)).accessibilityIdentifier("album.filename")
                        .accessibilityLabel("Output name")
                        .helpTag("Leave empty for a numbered name. AUdit adds .wav.")
                }
            }
            let row = review.entries[index]
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.output).fontWeight(.medium)
                    Text("Source frames \(track.range.lowerBound)–\(track.range.upperBound), end excluded.")
                    if track.normalizedISRC.isEmpty { Text("No ISRC assigned.") }
                    if model.artist.isEmpty { Text("Set the artist under Delivery to include it in the tags.") }
                    ForEach(Array((row.errors + row.notes).enumerated()), id: \.offset) { Text($0.element) }
                }.font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 68, maxHeight: 106)
        }
    }

    @ViewBuilder private var transfer: some View {
        HStack {
            Text("Test tone (Hz)")
            TextField("Test tone frequency", value: $model.tone, format: .number).frame(width: 88)
                .accessibilityIdentifier("album.tone")
            Text("Channel")
            TextField("Tone channel", value: $model.channel, format: .number).frame(width: 48)
                .accessibilityIdentifier("album.channel")
            Button("Measure Selection") { model.measure() }
                .disabled(!model.current || model.source.selection.isEmpty).accessibilityIdentifier("album.measure")
        }
        if let speed = model.speed {
            Text(speed.text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Toggle("Correct steady speed in the master", isOn: $model.compensate)
                .accessibilityIdentifier("album.compensate")
        }
        HStack {
            Text("Quiet (dBFS)")
            TextField("Quiet threshold", value: $model.threshold, format: .number).frame(width: 64)
                .accessibilityIdentifier("album.quiet")
            Text("Minimum (s)")
            TextField("Minimum quiet time", value: $model.quiet, format: .number).frame(width: 60)
                .accessibilityIdentifier("album.seconds")
            Button("Detect Tracks…") { replaceList = true }.accessibilityIdentifier("album.detect")
        }
        Text("Measure the marked test tone. Repair the recording in its editor, then refresh here. The original transfer stays available for delivery.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var reference: some View {
        HStack {
            Text("Align track start with reference frame")
            TextField("Reference frame", value: $model.referenceFrame, format: .number.grouping(.never))
                .accessibilityIdentifier("album.offset")
            Button("Load Reference…") {
                ToolPanels.audioFiles(multiple: false) { if let url = $0.first { model.loadReference(url) } }
            }.disabled(model.index == nil).accessibilityIdentifier("album.load")
        }
        HStack {
            Button("Hear Master") { model.compare(0) }.accessibilityIdentifier("album.master")
            Button("Hear Reference") { model.compare(1) }.accessibilityIdentifier("album.reference")
            Text(model.referenceName).lineLimit(1).truncationMode(.middle)
        }.disabled(model.comparison.count != 2)
        Text("Use the album sample rate for the reference position. Switch during playback to hear the same passage at matched levels.")
            .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private var delivery: some View {
        HStack {
            Text("Artist")
            TextField("Artist", text: $model.artist).accessibilityIdentifier("album.artist")
        }
        Toggle("Include original transfer as 64-bit float WAV", isOn: $model.includeArchive)
            .accessibilityIdentifier("album.archive")
        Toggle("Include numbered WAV tracks without added gaps", isOn: $model.splitTracks)
            .accessibilityIdentifier("album.separate")
        HStack {
            Picker("Listening copy", selection: $model.listening) {
                Text("None").tag(AudioEncoding?.none)
                Text("AAC").tag(Optional(AudioEncoding.aac))
                Text("MP3").tag(Optional(AudioEncoding.mp3))
                Text("Apple Lossless").tag(Optional(AudioEncoding.alac))
            }.accessibilityIdentifier("album.listening")
            Button("Save Album…") { ToolPanels.folder { model.deliver($0) } }
                .disabled(!model.current || model.review?.valid != true || model.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("album.save")
        }
        Text("Includes a continuous 64-bit float WAV, labels, compatible CUE and verification report. Check the original for private material.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

extension AlbumView {
    static var shortcutTargets: Set<ShortcutTarget> {
        let actions = [
            "join": "Play Next Join", "refresh": "Refresh Edited Audio", "play": "Play Track", "stop": "Stop", "transitions": "Play Transitions",
            "up": "Move Up", "down": "Move Down", "remove": "Remove", "add": "Add Selection", "replace": "Use Selection",
            "import": "Import CUE or Labels…", "measure": "Measure Selection", "compensate": "Correct steady speed in the master",
            "detect": "Detect Tracks…", "load": "Load Reference…", "master": "Hear Master", "reference": "Hear Reference",
            "archive": "Include original transfer as 64-bit float WAV", "separate": "Include numbered WAV tracks without added gaps",
            "listening": "Listening copy", "save": "Save Album…"
        ]
        let fields = [
            "artist": "Artist", "isrc": "ISRC", "filename": "Output name",
            "name": "Album name", "order": "Album order", "context": "Context seconds", "title": "Track title",
            "gap": "Gap after in frames", "gain": "Track gain in dB", "tone": "Test tone frequency", "channel": "Tone channel",
            "quiet": "Quiet threshold", "seconds": "Minimum quiet time", "offset": "Reference frame"
        ]
        let sections = Page.allCases.map {
            ShortcutTarget(kind: "control", context: scope, name: "album.page." + $0.rawValue, action: "Activate", label: $0.rawValue)
        }
        return Set(actions.map { ShortcutTarget(kind: "control", context: scope, name: "album." + $0.key, action: "Activate", label: $0.value) })
            .union(sections)
            .union(SequenceEditor.targets)
            .union(fields.map { ShortcutTarget(kind: "control", context: scope, name: "album." + $0.key, action: "Focus", label: $0.value) })
    }
}
