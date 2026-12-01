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
    @State private var applyFailed = false

    init(session: TimelineSession, trackID: UUID, region: TimelineRegion) {
        self.session = session
        self.trackID = trackID
        self.region = region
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
              let start = Int(start), let lower = Int(lower), let upper = Int(upper),
              let fadeIn = Int(fadeIn), let fadeOut = Int(fadeOut) else { return nil }
        return region.editing(start: start, lower: lower, upper: upper, fadeIn: fadeIn, fadeOut: fadeOut,
                              gainDB: gainDB, mediaFrames: frames)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Clip Settings").font(.headline)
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
                    if session.applyClipEdit(edited, replacing: region, on: trackID) { dismiss() }
                    else { applyFailed = true }
                }.disabled(edited == nil).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(minWidth: 360).shortcutScope(Self.scope)
        .onAppear { gainFocused = true }
    }
}
