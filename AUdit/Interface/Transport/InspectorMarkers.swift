import SwiftUI

/// Source markers use source frames internally. The inspector always
/// presents document frames, including for clips trimmed at either end.
struct InspectorMarker: Identifiable, Equatable {
    enum ID: Hashable {
        case document(Int)
        case source(region: UUID, frame: Int)
    }

    let id: ID
    let cue: AudioClip.Cue
    let position: Int
    let source: UUID?
    let location: String
    let locked: Bool

    var label: String {
        (cue.name.isEmpty ? "Marker" : cue.name) + " · " + position.formatted() + " · " + location
    }
}

extension SelectionEndsTarget {
    var markers: [InspectorMarker] {
        switch self {
        case .waveform(let session):
            return session.clip.cuePoints.map {
                .init(id: .document($0.frame), cue: $0, position: $0.frame, source: nil,
                      location: "Sound", locked: session.isBusy)
            }
        case .project(let session):
            let project = session.project
            let locked = Set(project.mediaTracks.filter(\.locked).flatMap { $0.regions.map(\.asset) })
            var rows = project.projectCues.map {
                InspectorMarker(id: .document($0.frame), cue: $0, position: $0.frame, source: nil,
                                location: "Project", locked: !session.editingAvailable)
            }
            for track in project.tracks {
                for clip in track.regions {
                    let audio = project.assets[clip.asset]
                    let missing = project.missingMedia[clip.asset]
                    for cue in audio?.cuePoints ?? missing?.cues ?? [] {
                        guard clip.source.contains(cue.frame) ||
                                (cue.frame == clip.source.upperBound && cue.frame == (audio?.frameCount ?? missing?.frames))
                        else { continue }
                        rows.append(.init(id: .source(region: clip.id, frame: cue.frame), cue: cue,
                                          position: clip.start + (cue.frame - clip.source.lowerBound),
                                          source: clip.asset, location: session.trackNames[track] + " · " + clip.name,
                                          locked: audio == nil || !session.editingAvailable || locked.contains(clip.asset)))
                    }
                }
            }
            return rows.sorted { $0.position < $1.position }
        }
    }

    /// Recheck identity and containment at commit. A source marker affects
    /// every reference, including regions that share an underlying take.
    func update(_ marker: InspectorMarker, name: String, position: Int) -> Bool {
        guard !marker.locked, (0...frames).contains(position), markers.contains(marker) else { return false }
        if marker.cue.name == name, marker.position == position { return true }
        var edited = marker.cue
        edited.name = name
        edited.frame = position
        var nextID = InspectorMarker.ID.document(position)
        switch self {
        case .waveform(let session):
            guard marker.position == position || !session.cues.contains(position) else { return false }
            session.editCue(at: marker.position, to: position, name: name)
        case .project(let session):
            var next = session.project
            if case .source(let region, _) = marker.id {
                guard let source = marker.source, var audio = next.assets[source],
                      let clip = next.tracks.lazy.flatMap(\.regions).first(where: { $0.id == region }),
                      position >= clip.start,
                      position < clip.end || position == clip.end && clip.source.upperBound == audio.frameCount,
                      let index = audio.cuePoints.firstIndex(of: marker.cue) else { return false }
                edited.frame = clip.source.lowerBound + (position - clip.start)
                guard edited.frame == marker.cue.frame || !audio.cueFrames.contains(edited.frame) else { return false }
                audio.cuePoints[index] = edited
                next.assets[source] = audio
                nextID = .source(region: region, frame: edited.frame)
            } else {
                guard let index = next.projectCues.firstIndex(of: marker.cue),
                      marker.position == position || !next.projectCues.contains(where: { $0.frame == position })
                else { return false }
                next.projectCues[index] = edited
                next.projectCues.sort { $0.frame < $1.frame }
            }
            guard session.commit(next, action: "Edit Marker") else { return false }
        }
        panels.selectedMarker = nextID
        if panels.pin == .marker(marker.id) { panels.pin = .marker(nextID) }
        // Moving a marker away from the playhead must not seek the document.
        if panels.pin == nil, marker.position != position { panels.page = .markers }
        return true
    }
}

struct InspectorMarkers: View {
    let target: SelectionEndsTarget
    var following: InspectorMarker.ID?

    var body: some View {
        let rows = target.markers
        let panels = target.panels
        let selected = following ?? panels.selectedMarker.flatMap { id in rows.contains { $0.id == id } ? id : nil }
        let marker = selected.map { id in rows.first(where: { $0.id == id }) } ?? rows.first
        Text("Marker").font(.headline).accessibilityAddTraits(.isHeader)
        if let marker {
            if following == nil {
                Picker("Marker", selection: Binding(get: { marker.id }, set: { panels.selectedMarker = $0 })) {
                    ForEach(rows) { row in Text(row.label).tag(row.id) }
                }
                .labelsHidden().accessibilityIdentifier("inspector.marker")
            }
            Text(marker.location).foregroundStyle(.secondary)
            Group {
                InspectorField("Name", "markerName", value: marker.cue.name) { text in
                    target.update(marker, name: text, position: marker.position)
                }
                InspectorField("Position (frames)", "markerFrame", value: String(marker.position),
                               invalid: "Choose an unoccupied frame inside the source.") { text in
                    guard let position = FramePosition(marker.position, rate: target.rate, clock: target.programmeClock).parse(text)
                    else { return false }
                    return target.update(marker, name: marker.cue.name, position: position)
                }
            }
            .id(marker.id)
            .disabled(marker.locked)
            LabeledContent("Time", value: EditorTime.string(frame: marker.position, rate: target.rate))
            if marker.source != nil {
                LabeledContent("Source frame", value: marker.cue.frame.formatted())
                Text(marker.locked ? "A locked or unavailable source cannot be edited." :
                        "Editing this marker changes every clip that uses its source.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let index = marker.cue.discIndex {
                LabeledContent("Disc track", value: "\(index.track)")
                LabeledContent("Index", value: "\(index.index)")
            }
            Button("Go to Marker") {
                switch target {
                case .waveform(let session): session.seek(to: marker.position)
                case .project(let session): session.seek(marker.position)
                }
            }
            .disabled(!target.canPerform(.goToTime))
            .accessibilityIdentifier("inspector.goMarker")
        } else {
            Text(following == nil ? "No markers." : "This marker was removed. Unpin to follow the selection.")
        }
    }
}
