import SwiftUI

extension TimelineSession {
    /// One property change, one project snapshot and one undo, even if a
    /// selected track is hidden in a closed folder. Never silently skip a
    /// removed or locked member of a pinned selection.
    @discardableResult func editInspectedTracks(_ ids: Set<UUID>, action: String,
                                               change: (inout TimelineTrack) -> Void) -> Bool {
        guard editingAvailable, !captureStarting, !ids.isEmpty else { return false }
        var next = project
        let indices = next.tracks.indices.filter { ids.contains(next.tracks[$0].id) }
        guard indices.count == ids.count, indices.allSatisfy({ !next.tracks[$0].locked }) else { return false }
        for index in indices { change(&next.tracks[index]) }
        guard (try? next.validate()) != nil else { return false }
        return commit(next, action: action)
    }

    /// Use the same placement plan as dragging a clip. This enforces linked
    /// track locks, overlap policy and ripple before committing the move.
    func positionInspectedClip(_ clip: TimelineRegion, on track: UUID, at frame: Int) -> Bool {
        guard editingAvailable, !captureStarting,
              let plan = try? TimelineMovePlan(project, moving: clip, to: frame, from: track, into: track) else { return false }
        return commit(plan.project, action: "Move Clip")
    }
}

struct InspectorTracks: View {
    let session: TimelineSession
    let item: InspectorTarget

    var body: some View {
        if case .tracks(let ids) = item {
            let tracks = session.project.tracks.filter { ids.contains($0.id) }
            if tracks.count == ids.count, !tracks.isEmpty {
                Text("\(tracks.count) tracks").font(.headline).accessibilityAddTraits(.isHeader)
                Text(tracks.map { session.trackNames[$0] }.joined(separator: ", ")).foregroundStyle(.secondary)
                InspectorTrackFields(session: session, tracks: tracks).id(ids)
            } else { removed }
        } else if let pair = item.resolve(in: session.project) {
            let track = pair.track
            if let clip = pair.clip {
                InspectorClip(session: session, track: track, clip: clip).id(clip.id)
            } else {
                Text("Track").font(.headline).accessibilityAddTraits(.isHeader)
                InspectorTrackFields(session: session, tracks: [track]).id(track.id)
            }
            Button("Show in Timeline") {
                session.panels.expanded = false
                session.selectTrack(track.id)
                if let clip = pair.clip {
                    session.selectedRegion = clip.id
                    session.selection = clip.start..<clip.end
                    session.centreOverview(on: clip.start + clip.source.count / 2)
                }
                session.panels.returnToEditor(session, track: track.id)
            }
            .disabled(!session.timelineNavigationAvailable || !session.documentAllowsEdits())
            .accessibilityIdentifier("inspector.reveal")
        } else { removed }
    }

    private var removed: some View {
        Text("This item was removed. Unpin to follow the selection.").foregroundStyle(.secondary)
    }
}

/// A missing common value represents Mixed. Do not coerce a mixed set to
/// the first track's value just by giving a field focus.
private struct InspectorTrackFields: View {
    let session: TimelineSession
    let tracks: [TimelineTrack]
    private var ids: Set<UUID> { Set(tracks.map(\.id)) }
    private var locked: Bool { tracks.contains(where: \.locked) }
    private var editable: Bool { session.editingAvailable && !session.captureStarting && !locked }

    private func common<Value: Equatable>(_ get: (TimelineTrack) -> Value) -> Value? {
        guard let first = tracks.first else { return nil }
        let value = get(first)
        return tracks.allSatisfy { get($0) == value } ? value : nil
    }

    var body: some View {
        if tracks.count == 1, let track = tracks.first {
            InspectorField("Name", "trackName", value: track.name, invalid: "Enter a track name.") { value in
                let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return false }
                return session.editInspectedTracks(ids, action: "Rename Track") { $0.name = name }
            }.disabled(!editable)
            if let folder = track.folderID { Text(session.folderPath(folder)).foregroundStyle(.secondary) }
            if let row = TrackStatus(session).rows.first(where: { $0.id == track.id }) {
                Text(row.state).foregroundStyle(.secondary)
            }
            LabeledContent("Clips", value: track.regions.count.formatted())
        }
        if locked && tracks.count > 1 { Text("Unlock the selected tracks to edit them together.").foregroundStyle(.secondary) }
        Group {
            colour
            gain
            pan
            Divider()
            input
            output
        }.disabled(!editable)
        let effects = common(\.inserts)
        LabeledContent("Effects", value: effects.map { $0.isEmpty ? "None" : $0.map(\.descriptor.name).joined(separator: ", ") } ?? "Mixed")
        if tracks.count == 1, let track = tracks.first {
            Button("Track Effects…") { session.performTrackMenuCommand(.trackEffects, trackID: track.id) }
                .disabled(!session.canPerformTrackMenuCommand(.trackEffects, trackID: track.id))
                .accessibilityIdentifier("inspector.effects")
            Button("Track Settings…") { session.performTrackMenuCommand(.trackSettings, trackID: track.id) }
                .disabled(!session.canPerformTrackMenuCommand(.trackSettings, trackID: track.id))
                .accessibilityIdentifier("inspector.settings")
        }
        Button("Track Status") { session.perform(.showTrackStatus) }
            .disabled(!session.canPerform(.showTrackStatus))
            .accessibilityIdentifier("inspector.status")
    }

    private var colour: some View {
        let colour = common { $0.colour ?? "" }
        return Picker("Colour", selection: Binding(get: { colour }, set: { value in
            guard let value, value != colour else { return }
            session.editInspectedTracks(ids, action: "Track Colour") { $0.colour = value.isEmpty ? nil : value }
        })) {
            if colour == nil { Text("Mixed").tag(String?.none) }
            Text("None").tag("")
            ForEach(TrackColour.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
        }.accessibilityIdentifier("inspector.colour")
    }

    private var gain: some View {
        InspectorField("Gain (dB)", "trackGain", value: common(\.gainDB).map(InspectorField.number),
                       invalid: "Enter a gain from −96 to +24 dB.") { text in
            guard let gain = InspectorField.parse(text, range: -96...24) else { return false }
            return session.editInspectedTracks(ids, action: "Track Gain") { $0.gainDB = gain }
        }
    }

    private var pan: some View {
        InspectorField("Pan (%)", "pan", value: common(\.pan).map { InspectorField.number($0 * 100) },
                       invalid: "Enter −100 for left, 0 for centre or 100 for right, or a value in between.") { text in
            guard let percent = InspectorField.parse(text, range: -100...100) else { return false }
            return session.editInspectedTracks(ids, action: "Track Pan") {
                if $0.pan != percent / 100 { $0.stereoPanning = true }
                $0.pan = percent / 100
            }
        }
    }

    private enum Source: Hashable { case none, value(CaptureSource) }

    @ViewBuilder private var input: some View {
        let source = common { $0.input.map { Source.value($0.source) } ?? Source.none }
        Picker("Input", selection: Binding(get: { source }, set: { value in
            guard let value, value != source else { return }
            switch value {
            case .none:
                session.editInspectedTracks(ids, action: "Remove Input") {
                    $0.input = nil
                    $0.armed = false
                    $0.monitorsInput = false
                }
            case .value(let id):
                guard let choice = session.availableInputs.first(where: { $0.id == id }), choice.channels > 0 else { return }
                session.editInspectedTracks(ids, action: "Track Input") {
                    let stereo = session.project.format(of: $0) == .stereo
                    $0.input = RecordingRoute(source: id, firstChannel: 0, channels: min(stereo ? 2 : 1, choice.channels))
                    if !id.isHardware { $0.monitorsInput = false }
                }
            }
        })) {
            if source == nil { Text("Mixed").tag(Source?.none) }
            Text("None").tag(Source.none)
            if case .value(let id) = source, !session.availableInputs.contains(where: { $0.id == id }) {
                Text("Unavailable input").tag(Source.value(id))
            }
            ForEach(session.availableInputs.filter { $0.channels > 0 }) { choice in
                Text(choice.name).tag(Source.value(choice.id))
            }
        }.accessibilityIdentifier("inspector.input")
        if case .value(let id) = source, let choice = session.availableInputs.first(where: { $0.id == id }), choice.channels > 0 {
            channelFields(choice)
        }
    }

    @ViewBuilder private func channelFields(_ choice: InputChoice) -> some View {
        let first = common { $0.input?.firstChannel ?? 0 }
        let count = common { $0.input?.channels ?? 1 }
        Picker("First channel", selection: Binding(get: { first }, set: { value in
            guard let value, (0..<choice.channels).contains(value) else { return }
            session.editInspectedTracks(ids, action: "First Input Channel") { track in
                guard var route = track.input else { return }
                route.firstChannel = value
                route.channels = min(route.channels, choice.channels - value)
                track.input = route
            }
        })) {
            if first == nil { Text("Mixed").tag(Int?.none) }
            if let first, first >= choice.channels { Text("Unavailable").tag(first) }
            ForEach(0..<choice.channels, id: \.self) { index in Text(String(index + 1)).tag(index) }
        }.accessibilityIdentifier("inspector.firstChannel")
        let canUseStereo = tracks.allSatisfy { ($0.input?.firstChannel ?? 0) < choice.channels - 1 }
        Picker("Channels", selection: Binding(get: { count }, set: { value in
            guard let value, value == 1 || value == 2 && canUseStereo else { return }
            session.editInspectedTracks(ids, action: "Input Channels") { $0.input?.channels = value }
        })) {
            if count == nil { Text("Mixed").tag(Int?.none) }
            Text("Mono").tag(1)
            Text("Stereo").tag(2).disabled(!canUseStereo)
        }.accessibilityIdentifier("inspector.channelCount")
    }

    private var output: some View {
        let current = common { $0.automation?.output?.uuidString ?? "" }
        let occupied = Set(tracks.flatMap { Array($0.automation?.sends.keys ?? [:].keys) }).union(ids)
        let choices = session.project.tracks.filter { !occupied.contains($0.id) && $0.automation?.destinations.isEmpty != false }
        let receiving = !ids.isDisjoint(with: session.project.busIDs)
        return Picker("Output", selection: Binding(get: { current }, set: { value in
            guard let value, value != current, !receiving else { return }
            session.editInspectedTracks(ids, action: "Track Output") { track in
                var mix = track.automation ?? TrackAutomation()
                mix.output = UUID(uuidString: value)
                track.automation = mix
            }
        })) {
            if current == nil { Text("Mixed").tag(String?.none) }
            Text("Master").tag("")
            ForEach(choices) { track in Text(session.trackNames[track]).tag(track.id.uuidString) }
        }
        .disabled(receiving)
        .accessibilityIdentifier("inspector.output")
        .helpTag(receiving ? "Return tracks feed the master output." : "Route these tracks to the master or an available bus.")
    }
}
