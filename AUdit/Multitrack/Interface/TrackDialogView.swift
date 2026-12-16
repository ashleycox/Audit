import SwiftUI

struct TrackDialogView: View {
    let session: TimelineSession
    let dialog: TrackDialog
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var folderID: UUID?
    @State private var destinationTrack: UUID?

    init(session: TimelineSession, dialog: TrackDialog) {
        self.session = session
        self.dialog = dialog
        switch dialog {
        case .rename(let id): _name = State(initialValue: session.project.tracks.first { $0.id == id }?.name ?? "")
        case .renameFolder(let id): _name = State(initialValue: session.project.folders.first { $0.id == id }?.name ?? "")
        default: _name = State(initialValue: "")
        }
        if case .moveFolder(let id) = dialog {
            _folderID = State(initialValue: session.project.folders.first { $0.id == id }?.parentID)
        } else { _folderID = State(initialValue: session.selectedTrack?.folderID) }
        if case .moveClipToTrack(let source, _) = dialog {
            _destinationTrack = State(initialValue: session.project.tracks.first { $0.id != source && !$0.locked }?.id)
        }
    }

    var body: some View {
        switch dialog {
        case .headerControls: TrackHeaderControls()
        case .settings(let id):
            if let track = session.project.tracks.first(where: { $0.id == id }) { TrackInspector(session: session, track: track) }
        case .clipSettings(let trackID, let region):
            ClipInspector(session: session, trackID: trackID, region: region)
        case .moveClipToTrack(let source, let clip):
            let title = "Move Clip to Track"
            VStack(alignment: .leading, spacing: 12) {
                Text(clip.name).font(.headline)
                Picker("Destination track", selection: $destinationTrack) {
                    ForEach(session.project.tracks.filter { $0.id != source && !$0.locked }) { track in
                        Text(session.trackNames[track]).tag(Optional(track.id))
                    }
                }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Move Clip") {
                        guard let destinationTrack else { return }
                        session.trackDialog = nil
                        _ = session.moveClip(to: clip.start, replacing: clip, from: source, into: destinationTrack)
                    }.disabled(destinationTrack == nil).keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(minWidth: 320).shortcutScope(title)
        case .crossfade(let draft):
            TimelineCrossfadeSheet(session: session, draft: draft)
        case .previewMono(let id):
            if let track = session.project.tracks.first(where: { $0.id == id }) {
                MonoConversionSheet(name: session.trackNames[track], canPreview: track.duration > 0) {
                    let first = track.regions.map(\.start).min() ?? 0
                    let marked = session.selection.clamped(to: 0..<track.duration)
                    let start = marked.isEmpty ? first : marked.lowerBound
                    let limit = marked.isEmpty ? track.duration : marked.upperBound
                    let end = start + min(limit - start, Int(session.rate * 8))
                    guard start < end else { throw TimelineFailure.invalid("Choose a passage with audio to preview.") }
                    session.halt(at: session.currentPosition())
                    return try await session.project.conversionPreview(trackID: track.id, within: start..<end, to: .mono)
                } onConvert: {
                    // Commit the conversion only if the selection still identifies the track whose
                    // audio the user previewed.
                    if session.selectedTracks == [track.id] { session.convertSelectedTrack(to: .mono) }
                }
            }
        case .combineAudible:
            VStack(alignment: .leading, spacing: 12) {
                Text("Combine Audible Tracks").font(.headline)
                Text("Mute and solo exclude these tracks from the audio mix. Restore Source Tracks recovers every selected track.")
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView { Text(session.selectionExcludedFromMix.map { session.trackNames[$0] }.joined(separator: ", ")).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 80)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Combine") { session.combineSelectedTracks(); dismiss() }.keyboardShortcut(.defaultAction)
                }
            }.frame(width: 340).padding(20).shortcutScope("Combine Audible Tracks")
        case .moveToFolder, .moveFolder:
            VStack(alignment: .leading, spacing: 16) {
                Picker(movingFolderID == nil ? "Move selected tracks to" : "Move folder to", selection: $folderID) {
                    Text("Outside Folders").tag(nil as UUID?)
                    ForEach(session.project.folders.filter { !excludedDestinations.contains($0.id) }) { folder in
                        Text(session.folderPath(folder.id)).tag(Optional(folder.id))
                    }
                }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Move") {
                        if let id = movingFolderID { session.moveFolder(id, into: folderID) }
                        else { session.moveSelectedTracks(to: folderID) }
                        dismiss()
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(minWidth: 320).shortcutScope("Move Tracks to Folder")
        case .newFolder, .newSubfolder, .rename, .renameFolder:
            let title = creatingFolder ? "New Track Folder" : (isTrackRename ? "Rename Track" : "Rename Folder")
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                TextField(isTrackRename ? "Track name" : "Folder name", text: $name)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(creatingFolder ? "Create" : "Rename") { saveName(); dismiss() }
                        .disabled(trimmedName.isEmpty).keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(minWidth: 320).shortcutScope(title)
        }
    }

    private var creatingFolder: Bool {
        switch dialog { case .newFolder, .newSubfolder: true; default: false }
    }
    private var movingFolderID: UUID? { if case .moveFolder(let id) = dialog { id } else { nil } }
    private var excludedDestinations: Set<UUID> { movingFolderID.map(session.descendantFolderIDs) ?? [] }
    private var isTrackRename: Bool { if case .rename = dialog { true } else { false } }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func saveName() {
        guard !trimmedName.isEmpty else { return }
        switch dialog {
        case .newFolder: session.createFolder(named: trimmedName)
        case .newSubfolder(let parent): session.createFolder(named: trimmedName, inside: parent, movingSelection: false)
        case .renameFolder(let id): session.renameFolder(id, to: trimmedName)
        case .rename(let id):
            guard session.project.tracks.contains(where: { $0.id == id && !$0.locked }) else { return }
            session.updateTrack(id, action: "Rename Track") { $0.name = trimmedName }
        default: break
        }
    }
}

