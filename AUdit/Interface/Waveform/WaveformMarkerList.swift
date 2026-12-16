import SwiftUI

struct WaveformMarkerList: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var order = AudioListOrder.position
    @State private var preview: RowAudition
    @State private var selectedFrame: Int?
    @State private var editing: AudioClip.Cue?
    @State private var returnsToResults = false
    @FocusState private var keyboardFocus: Focus?
    @AccessibilityFocusState private var accessibilityFocus: Focus?

    private enum Focus: Hashable { case search, results, row(Int) }
    static let scope = "Waveform Markers"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("waveformMarkers.clear", "Clear Search", "Activate"),
        ("waveformMarkers.search", "Search Markers", "Focus"),
        ("waveformMarkers.results", "Marker Results", "Focus"),
        ("waveformMarkers.sort", "Sort by", "Activate"),
        ("waveformMarkers.reveal", "Reveal", "Activate"),
        ("waveformMarkers.go", "Go to Marker", "Activate"),
        ("waveformMarkers.audition", "Audition Around Marker", "Activate"),
        ("waveformMarkers.edit", "Rename or Move Marker…", "Activate"),
        ("waveformMarkers.delete", "Delete Marker", "Activate"),
        ("waveformMarkers.start", "Set Selection Start", "Activate"),
        ("waveformMarkers.finish", "Set Selection Finish", "Activate"),
        ("waveformMarkers.close", "Close", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: $0.2, label: $0.1) })

    init(session: EditorSession) {
        self.session = session
        _preview = State(initialValue: RowAudition(defaults: session.defaults))
        _selectedFrame = State(initialValue: session.nearestMarker(to: session.position, within: session.clip.frameCount))
    }

    private var rows: [AudioClip.Cue] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let markers = session.clip.cuePoints
        let filtered = terms.isEmpty ? markers : markers.filter { marker in
            let text = "\(marker.displayName ?? "Unnamed marker") \(time(marker.frame)) \(marker.frame.formatted()) \(marker.frame)"
            return terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
        if order == .reverse { return filtered.reversed() }
        guard order == .name else { return filtered }
        return filtered.sorted { a, b in order.precedes(a.name, b.name) ?? (a.frame < b.frame) }
    }

    var body: some View {
        if let editing {
            NavigationFields(rate: session.clip.sampleRate, frameCount: session.clip.frameCount, origin: "Waveform", clock: session.programmeClock,
                             entry: .cue(frame: editing.frame, name: editing.name, occupied: Set(session.cues), save: { frame, name in
                // Verify the marker is still present before applying the edit. The sheet
                // holds the original cue while the user edits its draft.
                guard session.clip.cuePoints.contains(editing), session.canUseMarker(at: editing.frame) else { return }
                session.editCue(at: editing.frame, to: frame, name: name)
                selectedFrame = frame
            }), onClose: {
                returnsToResults = true
                self.editing = nil
            })
        } else {
            browser
        }
    }

    private var browser: some View {
        let rows = rows
        let selected = selectedFrame.flatMap { frame in rows.first { $0.frame == frame } }
        let canUseMarker = selected.map { session.canUseMarker(at: $0.frame) } == true
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Markers").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                AudioListOrder.picker($order, choices: [.position, .name, .reverse], identifier: "waveformMarkers.sort")
            }
            HStack {
                TextField("Search Markers", text: $query)
                    .accessibilityIdentifier("waveformMarkers.search")
                    .focused($keyboardFocus, equals: .search).accessibilityFocused($accessibilityFocus, equals: .search)
                    .onSubmit { if !rows.isEmpty { focusResults(rows) } }
                if !rows.isEmpty || query.isEmpty {
                    ClearListFilter(identifier: "waveformMarkers.clear") { query = ""; focusSearch() }
                        .disabled(query.isEmpty)
                }
            }
            if rows.isEmpty {
                if query.isEmpty {
                    Text("This waveform has no markers.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptySearchResults(message: "No matching markers.", identifier: "waveformMarkers.clear", scope: Self.scope) {
                        query = ""
                        focusSearch()
                    }
                }
            } else {
                List(rows, id: \.frame, selection: $selectedFrame) { marker in row(marker).tag(marker.frame) }
                    .listStyle(.inset)
                    .accessibilityLabel("Marker Results")
                    .accessibilityIdentifier("waveformMarkers.results")
                    .focused($keyboardFocus, equals: .results).accessibilityFocused($accessibilityFocus, equals: .results)
            }
            if let message = preview.message { Text(message).foregroundStyle(.red) }
            actions(selected).disabled(!canUseMarker)
            HStack {
                Button("Delete Marker", role: .destructive) {
                    guard let selected, session.canUseMarker(at: selected.frame) else { return }
                    session.deleteMarker(at: selected.frame)
                    let index = rows.firstIndex { $0.frame == selected.frame } ?? 0
                    let remaining = rows.filter { $0.frame != selected.frame }
                    selectedFrame = remaining.indices.contains(index) ? remaining[index].frame : remaining.last?.frame
                    if selectedFrame != nil { focusResults(rows) }
                    else { focusSearch() }
                }.accessibilityIdentifier("waveformMarkers.delete").disabled(!canUseMarker)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("waveformMarkers.close")
            }
        }
        .padding(20).frame(width: 420, height: 340).shortcutScope(Self.scope)
        .task {
            if !rows.contains(where: { $0.frame == selectedFrame }) { selectedFrame = rows.first?.frame }
            if returnsToResults, !rows.isEmpty { focusResults(rows) }
            else { focusSearch() }
        }
        // Reconcile selection only when result frames change. A renamed marker retains its
        // selected frame if search still includes it.
        .onChange(of: rows.map(\.frame)) { _, frames in
            if let selectedFrame, frames.contains(selectedFrame) { return }
            selectedFrame = frames.first
        }
        .onChange(of: selectedFrame) { preview.stop() }
        .onDisappear { preview.stop() }
        .onChange(of: accessibilityFocus) { _, focus in
            if case .row(let frame) = focus { selectedFrame = frame }
        }
    }

    private func row(_ marker: AudioClip.Cue) -> some View {
        HStack(spacing: 8) {
            Text(marker.displayName ?? "Unnamed marker").lineLimit(1)
            Spacer(minLength: 8)
            Text(time(marker.frame)).monospacedDigit()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marker.displayName ?? "Unnamed marker")
        .accessibilityValue("\(EditorTime.spoken(marker.frame, rate: session.clip.sampleRate, units: "seconds")), frame \(marker.frame.formatted())")
        .accessibilityFocused($accessibilityFocus, equals: .row(marker.frame))
    }

    private func actions(_ marker: AudioClip.Cue?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Go to Marker") { if let marker { session.goToMarker(at: marker.frame) } }
                    .accessibilityIdentifier("waveformMarkers.go")
                Button(preview.playing ? "Stop Audition" : "Audition Around Marker") {
                    if preview.playing { preview.stop() }
                    else if let marker { session.previewMarker(at: marker.frame, using: preview) }
                }.accessibilityIdentifier("waveformMarkers.audition")
                Button("Reveal") { if let marker { session.revealMarker(at: marker.frame) } }
                    .helpTag("Centre the view on this marker. Keep the playhead and brackets in place.")
                    .accessibilityIdentifier("waveformMarkers.reveal")
            }
            HStack {
                Button("Rename or Move Marker…") { if let marker { editing = marker } }
                    .accessibilityIdentifier("waveformMarkers.edit")
            }
            HStack {
                Button("Set Selection Start") { if let marker { session.setSelectionBoundary(atMarker: marker.frame, start: true) } }
                    .accessibilityIdentifier("waveformMarkers.start")
                Button("Set Selection Finish") { if let marker { session.setSelectionBoundary(atMarker: marker.frame, start: false) } }
                    .accessibilityIdentifier("waveformMarkers.finish")
            }
        }
    }

    private func focusSearch() {
        keyboardFocus = .search
        accessibilityFocus = .search
    }

    // Restore keyboard and VoiceOver focus to an existing marker after a nested sheet.
    // Filtering or an edit can invalidate the previously selected frame.
    private func focusResults(_ rows: [AudioClip.Cue]) {
        keyboardFocus = .results
        if let frame = selectedFrame ?? rows.first?.frame {
            selectedFrame = frame
            accessibilityFocus = .row(frame)
        } else { accessibilityFocus = .results }
    }

    private func time(_ frame: Int) -> String { EditorTime.string(frame: frame, rate: session.clip.sampleRate) }
}
