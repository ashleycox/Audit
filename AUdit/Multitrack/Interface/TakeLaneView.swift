import SwiftUI

struct TakeLaneView: View {
    let session: TimelineSession
    let destination: UUID
    let close: @MainActor () -> Void
    @State private var selected: UUID?
    @State private var first: String
    @State private var last: String
    @State private var fade = "10"
    @State private var linked = true
    @State private var loop = false
    @State private var context = false
    @State private var result = ""
    @FocusState private var focused: Bool

    init(session: TimelineSession, destination: UUID, close: @escaping @MainActor () -> Void) {
        self.session = session
        self.destination = destination
        self.close = close
        _loop = State(initialValue: AuditionContext(.takes, session.defaults).loop)
        let takes = session.project.takes(for: destination)
        let lane = takes.first(where: { session.selectedTracks.contains($0.id) }) ?? takes.last
        _selected = State(initialValue: lane?.id)
        let selection = session.selection
        let start = selection.isEmpty ? lane?.regions.map(\.start).min() ?? 0 : selection.lowerBound
        let end = selection.isEmpty ? lane?.duration ?? 0 : selection.upperBound
        _first = State(initialValue: String(start))
        _last = State(initialValue: String(end))
    }

    private var lanes: [TimelineTrack] { session.project.takes(for: destination) }
    private var comp: TimelineTrack? { session.project.tracks.first { $0.id == destination } }
    private var lane: TimelineTrack? { lanes.first { $0.id == selected } }
    private var multi: Bool {
        guard let pass = lane?.takeLane?.pass else { return false }
        return session.project.tracks.contains { $0.id != selected && $0.takeLane?.pass == pass }
    }
    private var range: Range<Int>? {
        guard let a = Int(first), let b = Int(last), a >= 0, b > a, b <= session.duration else { return nil }
        return a..<b
    }

    private var proposal: Result<TimelineProject.Comp, Error> {
        Result {
            guard let selected, let range else { throw TimelineFailure.invalid("Enter a start and finish within the project.") }
            guard let ms = try? Double(fade, format: .number, lenient: false), (0...5000).contains(ms) else {
                throw TimelineFailure.invalid("Enter a crossfade between 0 and 5,000 ms.")
            }
            return try session.project.comping(selected, within: range, fade: Int((ms * session.rate / 1000).rounded()),
                                                linked: linked && multi)
        }
    }

    var body: some View {
        let candidate = proposal
        let edit = try? candidate.get()
        VStack(alignment: .leading, spacing: 14) {
            Text("Takes and Comping").font(.title2.bold())
            if let comp {
                TakeStrip(track: comp, duration: session.duration, range: range, comp: true).padding(.horizontal, 7)
            }
            List(lanes, selection: $selected) { track in
                TakeStrip(track: track, duration: session.duration, range: range, comp: false).tag(track.id)
            }
            .frame(minHeight: 156, idealHeight: 208, maxHeight: 360)
            .listStyle(.bordered).focused($focused)
            .accessibilityLabel("Take lanes").shortcutField("takes.lanes")
            HStack(alignment: .bottom) {
                field("Start frame", value: $first, id: "first")
                field("Finish frame", value: $last, id: "last")
                field("Crossfade (ms)", value: $fade, id: "fade")
                Button("Whole Take", action: selectTake).accessibilityIdentifier("takes.whole").disabled(lane == nil)
            }.textFieldStyle(.roundedBorder)
            HStack(spacing: 18) {
                Toggle("Linked microphones", isOn: Binding(get: { multi && linked }, set: { linked = $0 })).accessibilityIdentifier("takes.link").disabled(!multi)
                Toggle("In mix", isOn: $context).accessibilityIdentifier("takes.context")
                Toggle("Loop", isOn: $loop).accessibilityIdentifier("takes.loop")
            }
            switch candidate {
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .success(let plan):
                let joins = plan.joins.map { $0.formatted() }.joined(separator: ", ")
                Text("Join lengths in frames · " + joins + (plan.joins.contains(0) ? "  ·  0 means no overlap" : ""))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !result.isEmpty { Text(result).font(.callout) }
            Divider()
            HStack {
                Button("Play Take") { audition(proposed: false, plan: edit) }.accessibilityIdentifier("takes.play").disabled(edit == nil)
                Button("Play Comp") { audition(proposed: true, plan: edit) }.accessibilityIdentifier("takes.comp").disabled(edit == nil)
                Button("Play Current") { audition(proposed: true, plan: nil) }.accessibilityIdentifier("takes.current").disabled(range == nil || comp == nil)
                Button("Stop", action: stop).accessibilityIdentifier("takes.stop").disabled(!session.previewingEdit)
                Spacer()
                Button("Done", action: close).accessibilityIdentifier("takes.done").keyboardShortcut(.cancelAction)
                Button("Use Passage") { apply(edit) }.accessibilityIdentifier("takes.use").keyboardShortcut(.defaultAction)
                    .disabled(edit == nil || !session.editingAvailable || session.captureStarting)
            }
        }
        .padding(20).frame(minWidth: 700, idealWidth: 740)
        .onAppear { focused = true }
        .onChange(of: selected) { stop(); result = "" }
        .onChange(of: [first, last, fade]) { stop(); result = "" }
        .onChange(of: [linked, loop, context]) { stop() }
        .onDisappear(perform: stop)
    }

    private func field(_ title: String, value: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).accessibilityHidden(true)
            TextField(title, text: value).monospacedDigit().shortcutField("takes." + id)
        }
    }

    private func selectTake() {
        guard let lane, let start = lane.regions.map(\.start).min() else { return }
        first = String(start)
        last = String(lane.duration)
    }

    private func stop() {
        if session.previewingEdit { session.halt() }
    }

    private func audition(proposed: Bool, plan: TimelineProject.Comp?) {
        guard let range, let lane else { return }
        var snapshot = proposed ? plan?.project ?? session.project : session.project
        let pass = lane.takeLane?.pass
        // Listen to the same set of microphones before and after the edit.
        // Solo already includes routed returns, so leave their mute state alone.
        let targets = plan?.targets ?? Set(snapshot.tracks.compactMap { track -> UUID? in
            guard track.id == lane.id || (linked && multi && track.takeLane?.pass == pass) else { return nil }
            return track.takeLane?.destination
        })
        for index in snapshot.tracks.indices {
            let track = snapshot.tracks[index]
            let auditioned = proposed ? targets.contains(track.id) :
                (track.id == lane.id || (linked && multi && track.takeLane?.pass == pass))
            if auditioned {
                snapshot.tracks[index].muted = false
                snapshot.tracks[index].solo = !context
            } else {
                snapshot.tracks[index].solo = false
                if targets.contains(track.id) || track.takeLane != nil { snapshot.tracks[index].muted = true }
            }
        }
        let settings = AuditionContext(.takes, session.defaults)
        let contextSpan = settings.span(around: range, in: 0..<session.duration, rate: session.rate)
        // A raw take belongs to one pass. Only the edited mix may
        // legitimately include audio before or after the chosen passage.
        let span = proposed ? contextSpan.range : range
        result = proposed ? contextSpan.message ?? "" : ""
        let sequence = try? settings.sequence(for: span, rate: session.rate, looping: loop)
        session.play(1, from: span.lowerBound, until: span.upperBound, purpose: .browserAudition(snapshot), sequence: sequence)
    }

    private func apply(_ plan: TimelineProject.Comp?) {
        guard let range, let plan, session.editingAvailable, !session.captureStarting else { return }
        stop()
        if session.commit(plan.project, action: "Use Take Passage") {
            session.selection = range
            session.position = range.lowerBound
            result = "Used \(lane?.name ?? "take") on \(plan.targets.count) track\(plan.targets.count == 1 ? "" : "s")."
            session.speech.speak(result)
            focused = true
        }
    }
}

/// All lanes share the project time axis. The tinted interval is the proposed
/// passage. The labels expose the same boundaries without relying on colour.
private struct TakeStrip: View {
    let track: TimelineTrack
    let duration: Int
    let range: Range<Int>?
    let comp: Bool

    var body: some View {
        let title = (comp ? "Comp · " : "") + track.name
        let bounds = "\(track.regions.map(\.start).min() ?? 0) – \(track.duration)"
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(bounds).monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }.frame(width: 206, alignment: .leading)
            Canvas { graphics, size in
                let scale = size.width / Double(max(1, duration))
                for region in track.regions {
                    let rect = CGRect(x: Double(region.start) * scale, y: 4, width: max(1, Double(region.source.count) * scale), height: size.height - 8)
                    let path = Path(roundedRect: rect, cornerRadius: 3)
                    graphics.fill(path, with: .color(comp ? .teal : .indigo))
                    graphics.stroke(path, with: .color(.primary.opacity(0.6)), lineWidth: 1)
                }
                if let range {
                    let rect = CGRect(x: Double(range.lowerBound) * scale, y: 1, width: Double(range.count) * scale, height: size.height - 2)
                    graphics.fill(Path(rect), with: .color(.orange.opacity(0.34)))
                    graphics.stroke(Path(rect.insetBy(dx: 1, dy: 0)), with: .color(.primary), lineWidth: 2)
                }
            }.frame(height: 34).background(.quaternary, in: .rect(cornerRadius: 4))
        }.padding(.vertical, 4)
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
            .accessibilityValue("Frames \(bounds), \(track.regions.count) clips")
    }
}
