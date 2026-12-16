import SwiftUI

struct ClipInspector: View {
    static let scope = "Clip Settings"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("clip.gain", "Gain (dB)", "Focus"),
        ("Timeline start (frames)", "Timeline start (frames)", "Focus"),
        ("Source start (frames)", "Source start (frames)", "Focus"),
        ("Source finish (frames)", "Source finish (frames)", "Focus"),
        ("Fade in (frames)", "Fade in (frames)", "Focus"),
        ("Fade out (frames)", "Fade out (frames)", "Focus"),
        ("clip.overlap", "When moving this clip", "Activate"),
        ("clip.inShape", "Fade in curve", "Activate"),
        ("clip.outShape", "Fade out curve", "Activate"),
        ("Cancel", "Cancel", "Activate"),
        ("Apply", "Apply", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: $0.2, label: $0.1) })

    let session: TimelineSession
    let trackID: UUID
    let region: TimelineRegion
    @Environment(\.dismiss) private var dismiss
    @FocusState private var gainFocused: Bool
    @State private var gain: String
    @State private var start: String
    @State private var lower: String
    @State private var upper: String
    @State private var fadeIn: String
    @State private var fadeOut: String
    @State private var overlap: ClipOverlap
    @State private var inShape: ClipFadeShape
    @State private var outShape: ClipFadeShape
    @State private var applyFailed = false
    @State private var expanded = false

    init(session: TimelineSession, trackID: UUID, region: TimelineRegion) {
        self.session = session
        self.trackID = trackID
        self.region = region
        _overlap = State(initialValue: region.overlapBehaviour.flatMap(ClipOverlap.init(rawValue:)) ?? .mix)
        _inShape = State(initialValue: region.fadeInShape ?? .linear)
        _outShape = State(initialValue: region.fadeOutShape ?? .linear)
        _gain = State(initialValue: region.gainDB.formatted(.number.grouping(.never).precision(.significantDigits(1...17))))
        _start = State(initialValue: String(region.start))
        _lower = State(initialValue: String(region.source.lowerBound))
        _upper = State(initialValue: String(region.source.upperBound))
        _fadeIn = State(initialValue: String(region.fadeIn))
        _fadeOut = State(initialValue: String(region.fadeOut))
    }

    private var gainDB: Double? {
        guard let value = try? Double(gain, format: .number.grouping(.never), lenient: false),
              TimelineRegion.gainRange.contains(value) else { return nil }
        return value
    }

    private var edited: TimelineRegion? {
        // Interpret trim offsets in source frames. Use the backing asset length when checking
        // whether the edited clip can be applied.
        guard let frames = session.project.assets[region.asset]?.frameCount, let gainDB,
              let start = FramePosition(region.start, rate: session.rate, clock: session.project.programmeClock).parse(start),
              let lower = FramePosition(region.source.lowerBound, rate: session.rate).parse(lower),
              let upper = FramePosition(region.source.upperBound, rate: session.rate).parse(upper),
              let fadeIn = FramePosition(region.fadeIn, rate: session.rate).parse(fadeIn),
              let fadeOut = FramePosition(region.fadeOut, rate: session.rate).parse(fadeOut) else { return nil }
        var result = region.editing(start: start, lower: lower, upper: upper, fadeIn: fadeIn, fadeOut: fadeOut,
                                    gainDB: gainDB, mediaFrames: frames)
        result?.fadeInShape = inShape == .linear ? nil : inShape
        result?.fadeOutShape = outShape == .linear ? nil : outShape
        result?.overlapBehaviour = overlap == .mix ? nil : overlap.rawValue
        return result
    }

    /// Trim-start changes both source and timeline start. Only a placement
    /// should move linked clips. Use the same plan as a pointer drag.
    private func movePlan(_ edited: TimelineRegion) throws -> TimelineMovePlan? {
        guard edited.start != region.start, edited.source == region.source else { return nil }
        var project = session.project
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }),
              let ci = project.tracks[index].regions.firstIndex(of: region) else {
            throw TimelineFailure.invalid("Reopen Clip Settings to review the latest edit.")
        }
        var moving = edited
        moving.start = region.start
        project.tracks[index].regions[ci] = moving
        return try TimelineMovePlan(project, moving: moving, to: edited.start, from: trackID, into: trackID)
    }

    private func curve(_ title: String, _ selection: Binding<ClipFadeShape>, _ id: String) -> some View {
        Picker(title, selection: selection) {
            Text("Linear amplitude").tag(ClipFadeShape.linear)
            Text("Linear decibels").tag(ClipFadeShape.logarithmic)
            Text("Equal power").tag(ClipFadeShape.equalPower)
        }.accessibilityIdentifier(id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Clip Settings").font(.headline)
            Text("Frame 0 is the start of the project or source. Source finish is excluded. Enter frames, seconds such as 1.5s, or a time. Use + or − for an offset.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                Section(region.name) {
                    TextField("Gain (dB)", text: $gain)
                        .accessibilityIdentifier("clip.gain")
                        .accessibilityHint("Enter a value from minus 96 to plus 24 decibels.")
                        .focused($gainFocused)
                    TextField("Timeline start (frames)", text: $start)
                        .accessibilityIdentifier("Timeline start (frames)")
                    TextField("Source start (frames)", text: $lower)
                        .accessibilityIdentifier("Source start (frames)")
                    TextField("Source finish (frames)", text: $upper)
                        .accessibilityIdentifier("Source finish (frames)")
                    TextField("Fade in (frames)", text: $fadeIn)
                        .accessibilityIdentifier("Fade in (frames)")
                    TextField("Fade out (frames)", text: $fadeOut)
                        .accessibilityIdentifier("Fade out (frames)")
                    curve("Fade in curve", $inShape, "clip.inShape")
                    curve("Fade out curve", $outShape, "clip.outShape")
                    Picker("When moving this clip", selection: $overlap) {
                        ForEach(ClipOverlap.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("clip.overlap")
                }
            }
            DisclosureGroup("Converted positions at " + session.rate.formatted() + " Hz", isExpanded: $expanded) {
                if let edited {
                    let timeline = FramePosition(edited.start, rate: session.rate, clock: session.project.programmeClock)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Project start  " + timeline.display(edited.start, in: .time) + " · frame " + String(edited.start))
                        if timeline.clock != nil { Text("Project timecode  " + timeline.display(edited.start, in: .picture)) }
                        Text("Source  " + timeline.display(edited.source.lowerBound, in: .time) + " – " + timeline.display(edited.source.upperBound, in: .time))
                        Text("Fades  " + timeline.display(edited.fadeIn, in: .time) + " · " + timeline.display(edited.fadeOut, in: .time))
                    }.frame(maxWidth: .infinity, alignment: .leading).monospacedDigit()
                } else { Text("Check the source, placement, fades and gain.") }
            }.accessibilityIdentifier("timeEntry.conversion")
            if let edited, edited.start != region.start, edited.source == region.source {
                if let preview = try? movePlan(edited) {
                    Text(preview.summary).monospacedDigit()
                } else {
                    Text("Move blocked. Check linked tracks, locks and overlaps.").foregroundStyle(.secondary)
                }
            }
            if applyFailed {
                Text("The clip could not be updated. Reopen Clip Settings and try again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if edited == nil {
                Text(gainDB == nil ? "Enter a gain from −96 to +24 dB." : "Check the clip start, source bounds and fade lengths.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let edited else { return }
                    do {
                        if let plan = try movePlan(edited) {
                            if session.commit(plan.project, action: "Edit Clip") { dismiss() }
                            else { applyFailed = true }
                        } else if session.applyClipEdit(edited, replacing: region, on: trackID) { dismiss() }
                        else { applyFailed = true }
                    } catch { applyFailed = true }
                }
                .disabled(edited == nil || !session.editingAvailable || edited.map { edit in
                    edit.start != region.start && edit.source == region.source && (try? movePlan(edit)) == nil
                } == true)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(minWidth: 465, idealWidth: 498, minHeight: expanded ? 575 : 490).shortcutScope(Self.scope)
        .onAppear { gainFocused = true }
    }
}
