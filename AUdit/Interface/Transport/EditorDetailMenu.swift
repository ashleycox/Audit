import AudioToolbox
import SwiftUI

extension SelectionEndsTarget {
    var editorWindow: NSWindow? {
        document?.windowControllers.first(where: { $0.window is DocumentWindow })?.window
    }

    var programmeClock: ProgrammeTimecode? {
        switch self {
        case .waveform(let session): session.programmeClock
        case .project(let session): session.project.programmeClock
        }
    }
}

/// A draft belongs to exactly one property and one model value. Typing must
/// never generate a history item for every keystroke or apply a stale edit to
/// a new selection. Return and Tab commit once, Escape cancels.
struct InspectorField: View {
    let label: String
    let identifier: String
    let value: String?
    var invalid = "Check this value."
    var save: (String) -> Bool
    @State private var draft: String?
    @State private var rejected = false
    @FocusState private var focused

    init(_ label: String, _ identifier: String, value: String?, invalid: String = "Check this value.",
         save: @escaping (String) -> Bool) {
        self.label = label
        self.identifier = "inspector." + identifier
        self.value = value
        self.invalid = invalid
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(label).accessibilityHidden(true)
                Spacer(minLength: 0)
                TextField(label, text: Binding(get: { draft ?? value ?? "" }, set: { draft = $0; rejected = false }),
                          prompt: Text(value == nil ? "Mixed" : ""))
                    .labelsHidden().frame(minWidth: 96, maxWidth: 120)
                    .focused($focused)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier(identifier)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, active in if !active { commit() } }
                    .onChange(of: value) { reset() }
                    .onExitCommand(perform: reset)
            }
            if rejected {
                Text(invalid).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func commit() {
        guard let draft else { return }
        if draft == value || save(draft) { reset() }
        else { rejected = true }
    }

    private func reset() {
        draft = nil
        rejected = false
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.significantDigits(1...15)))
    }

    static func parse(_ text: String, range: ClosedRange<Double>) -> Double? {
        guard let value = try? Double(text, format: .number.grouping(.never), lenient: false),
              value.isFinite, range.contains(value) else { return nil }
        return value
    }
}

/// Use the document's own command validation for actions launched from a
/// detached inspector. AppKit's key window will often be the inspector.
struct InspectorTool: View {
    let target: SelectionEndsTarget
    let command: EditorCommand

    var body: some View {
        let menus = ApplicationActions.auxiliaryMenus
        let window = target.editorWindow
        let local = [.measureCut, .measureCutAllTracks, .readLevels].contains(command)
        Button(command.title) { [weak window] in
            if local { target.perform(command); return }
            guard let window, window === target.editorWindow else { return }
            _ = menus?.runPaletteCommand(command, in: window)
        }
        .accessibilityIdentifier("inspector.tool." + command.rawValue)
        .disabled(local ? !target.canPerform(command) : window == nil || menus?.canRunPaletteCommand(command, in: window) != true)
    }
}

struct InspectorDocument: View {
    let target: SelectionEndsTarget

    var body: some View {
        Text(target.document?.displayName ?? name).font(.headline)
            .accessibilityAddTraits(.isHeader).textSelection(.enabled)
        LabeledContent("Duration", value: EditorTime.string(frame: target.frames, rate: target.rate))
        LabeledContent("Frames", value: target.frames.formatted())
        switch target {
        case .waveform(let session):
            InspectorField("Resample (Hz)", "rate", value: InspectorField.number(target.rate),
                           invalid: "Enter a whole number from 8,000 to 384,000 Hz.") { text in
                guard let rate = InspectorField.parse(text, range: 8_000...384_000),
                      let integer = Int(exactly: rate) else { return false }
                return session.resampleDocument(to: integer)
            }
            .disabled(session.isBusy || target.frames == 0)
            .helpTag("Resample the entire sound, including unselected channels.")
            if session.clip.rack != nil {
                Text("Resampling renders the current rack into the sound. Undo restores the editable steps.")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Channels", value: session.clip.channelCount.formatted())
            if let format = session.clip.sourceFormat {
                LabeledContent("Format", value: format.fileExtension.uppercased())
                if format.bits > 0 { LabeledContent("Bit depth", value: format.bits.formatted()) }
            }
            Divider()
            Text("File information").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(["TITLE", "ARTIST", "ALBUM"], id: \.self) { key in
                let current = session.clip.sourceFormat?.fileInformation?.values.text[key]
                InspectorField(key.capitalized, "tag." + key, value: current?.first ?? "") { text in
                    session.setInspectorTag(key, replacing: current, with: text)
                }.disabled(session.isBusy)
            }
        case .project(let session):
            LabeledContent("Sample rate", value: "\(target.rate.formatted()) Hz")
            LabeledContent("Tracks", value: session.project.tracks.count.formatted())
            LabeledContent("Markers", value: session.project.projectCues.count.formatted())
            LabeledContent("Media files", value: session.project.assets.count.formatted())
            let gain = session.project.masterGainDB
            InspectorField("Master gain (dB)", "masterGain", value: InspectorField.number(gain),
                           invalid: "Enter a gain from −96 to +24 dB.") { text in
                guard session.editingAvailable, gain == session.project.masterGainDB,
                      let value = InspectorField.parse(text, range: -96...24) else { return false }
                if value != gain { session.setMasterGain(value) }
                return true
            }
            .disabled(!session.editingAvailable)
            InspectorTool(target: target, command: .editMasterChain)
        }
        InspectorTool(target: target, command: .fileInformation)
        InspectorTool(target: target, command: .exportSound)
        Divider()
        Text("Monitoring").font(.headline).accessibilityAddTraits(.isHeader)
        InspectorTool(target: target, command: .playbackOutput)
        if case .waveform = target { InspectorTool(target: target, command: .soundStatistics) }
        InspectorTool(target: target, command: .readLevels)
        Divider()
        Text("History").font(.headline).accessibilityAddTraits(.isHeader)
        ForEach([EditorCommand.showEditStatus, .browseUndoHistory, .browseAnalysis, .showActivity], id: \.self) { command in
            InspectorTool(target: target, command: command)
        }
    }

    private var name: String {
        if case .waveform(let session) = target { return session.displayName }
        return "Project"
    }
}

extension EditorSession {
    /// A format change concerns the whole sound, even when a point or one
    /// channel is selected. Keep the old clip and the current brackets
    /// intact until conversion has succeeded and cancellation was checked.
    func resampleDocument(to hertz: Int) -> Bool {
        guard !isBusy, projectTarget == nil, clip.frameCount > 0, (8_000...384_000).contains(hertz) else { return false }
        let rate = Double(hertz)
        if rate == clip.sampleRate { return true }
        let source = clip
        let revision = waveformRevision
        runSelectionJob(title: "Resample") { [weak self] in
            let converted = try await EffectDefinition.catalog(.resample).render(source, values: ["rate": rate], clipboard: nil)
            try Task.checkCancellation()
            guard let self, waveformRevision == revision else { throw CancellationError() }
            guard converted.frameCount > 0, converted.sampleRate == rate,
                  converted.channelCount == source.channelCount else { throw AudioEditError.invalidFormat }
            let conversion = PlaybackEdit(before: 0..<source.frameCount, after: 0..<converted.frameCount)
            func remap(_ frame: Int) -> Int {
                conversion.map(frame, limit: converted.frameCount)
            }
            let range = remap(selection.lowerBound)..<remap(selection.upperBound)
            change(to: converted, playhead: remap(audiblePosition), selected: range,
                   name: "Resample", playbackEdit: conversion)
        }
        return true
    }

    /// The inspector edits the first value of three common tags. Preserve
    /// subsequent values, artwork and private tags for File Information.
    func setInspectorTag(_ key: String, replacing original: [String]?, with value: String) -> Bool {
        guard !isBusy, ["TITLE", "ARTIST", "ALBUM"].contains(key) else { return false }
        var updated = clip
        var format = updated.sourceFormat ?? .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24,
                                                   floatingPoint: false, metadata: [:], channelLayout: nil)
        var info = format.fileInformation ?? .init()
        guard info.values.text[key] == original else { return false }
        var tags = info.values
        let values = (value.isEmpty ? [] : [value]) + Array((original ?? []).dropFirst())
        tags.text[key] = values.isEmpty ? nil : values
        guard tags != info.values else { return true }
        info.update(tags)
        format.fileInformation = info
        updated.sourceFormat = format
        change(to: updated, playhead: position, selected: selection, name: "Edit File Information")
        return true
    }
}
