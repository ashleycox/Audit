import SwiftUI

struct StagedEditsView: View {
    private enum Scope: String, CaseIterable, Identifiable {
        case selected = "Selected Edit", included = "All Included Edits"
        var id: Self { self }
    }

    private enum Operation { case original, proposed, joins, removed, programme, apply }

    private struct Request: Identifiable {
        let id = UUID()
        let operation: Operation
        let entries: [StagedEdit]
    }

    nonisolated static let scope = "Review Staged Edits"
    static let shortcutTargets = Set([
        ("clicks", "Clicks", "Activate"), ("clipping", "Clipped peaks", "Activate"),
        ("threshold", "Impulse threshold in dBFS", "Focus"), ("tolerance", "Tolerance percent", "Focus"),
        ("scan", "Find Repairs", "Activate"), ("recheck", "Use Current Audio", "Activate"),
        ("scope", "Audition Scope", "Activate"), ("list", "Staged Edits", "Focus"),
        ("include", "Include Selected Edit", "Activate"), ("remove", "Remove Selected Edit", "Activate"),
        ("original", "Play Original", "Activate"), ("proposed", "Play Proposed", "Activate"),
        ("joins", "Play Joins", "Activate"), ("removed", "Play Removed", "Activate"),
        ("programme", "Play Programme", "Activate"), ("next", "Next", "Activate"), ("previous", "Previous", "Activate"),
        ("accept", "Accept and Next", "Activate"), ("skip", "Bypass and Next", "Activate"),
        ("reset", "Reset Bounds", "Activate"), ("gain", "Gain in decibels", "Focus"),
        ("setGain", "Set Gain", "Activate"), ("version", "Saved Version", "Activate"),
        ("history", "Keep the last 50 project edits", "Activate"),
        ("versionName", "Version name", "Focus"), ("saveVersion", "Save Version", "Activate"),
        ("reopen", "Reopen Applied Edits", "Activate"), ("editable", "Keep Editable", "Activate"),
        ("fade", "Crossfade frames", "Focus"),
        ("restore", "Restore Version", "Activate"), ("cycle", "Cycle Comparison", "Activate"),
        ("stop", "Stop", "Activate"), ("apply", "Apply Included Edits", "Activate"), ("close", "Close", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: "stagedEdits." + $0.0, action: $0.2, label: $0.1) }).union(ReviewNudge.allCases.map(\.target))

    let model: AnalysisWorkspace
    @State private var repair = RepairCentre()
    @State private var scanID: UUID?
    @State private var scope: Scope = .included
    @State private var selectedID: UUID?
    @State private var versionName = ""
    @State private var versionID: UUID?
    @State private var comparison = Operation.original
    @State private var nudgeDelta = 0
    @State private var announcement = ""
    @State private var request: Request?
    @State private var status = ""
    @State private var working = false
    @State private var auditioning = false
    @State private var player: AuditionPlayback

    init(model: AnalysisWorkspace, player: AuditionPlayback = AuditionPlayback()) {
        self.model = model
        _player = State(initialValue: player)
    }

    private var state: StagedEdits { model.stagedEdits }
    private var selected: StagedEdit? { state.entries.first(where: { $0.id == selectedID }) }
    private var included: [StagedEdit] { state.entries.filter(\.included) }
    private var audition: [StagedEdit] {
        if scope == .included { return included }
        guard var entry = selected else { return [] }
        entry.included = true
        return [entry]
    }
    private var current: [StagedEdit] { included.filter { $0.revision == model.source.revision } }
    private var conflict: (StagedEdit, StagedEdit)? { StagedEdit.conflict(in: current) }

    private var projection: StagedEditProjection {
        StagedEditProjection(current, channelCount: model.source.waveform?.clip.channelCount)
    }

    var body: some View {
        let proposal = projection
        let overlap = conflict
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(state.repairCentre ? "Repair Centre" : Self.scope).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(summary(proposal, conflicting: overlap != nil)).monospacedDigit()
            }
            Text(saveHint).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if state.repairCentre { repairControls }
            List(selection: $selectedID) {
                ForEach(state.entries) { edit in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(edit.title, systemImage: edit.included ? "checkmark.circle" : "circle")
                            .fontWeight(.medium).foregroundStyle(.primary)
                        Text(detail(edit, proposal: proposal, overlap: overlap))
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
                    .tag(edit.id)
                }
                if !state.receipts.isEmpty {
                    Section("Applied from This Review") {
                        ForEach(state.receipts) { edit in
                            appliedRow(edit)
                        }
                    }
                }
            }
            .accessibilityLabel("Staged Edits")
            .accessibilityIdentifier("stagedEdits.list")
            .frame(minHeight: 105, idealHeight: 170, maxHeight: 230)
            navigation
            HStack {
                Toggle("Include Selected Edit", isOn: Binding(get: { selected?.included == true }, set: { setIncluded($0) }))
                    .disabled(selected == nil || working)
                    .accessibilityIdentifier("stagedEdits.include")
                Button("Remove Selected Edit") { removeSelected() }
                    .disabled(selected == nil || working)
                    .accessibilityIdentifier("stagedEdits.remove")
                if let selected, selected.revision != model.source.revision, model.source.waveform != nil {
                    Button("Use Current Audio", action: recheck)
                        .disabled(!model.source.ready || model.busy || working)
                        .accessibilityIdentifier("stagedEdits.recheck")
                        .helpTag("Check the same frames and channels on the current audio. The edit stays excluded until you include it.")
                }
            }.accessibilityElement(children: .contain).accessibilityLabel("Included edits")
            adjustment
            if let stale = included.first(where: { $0.revision != model.source.revision }) {
                Label("“\(stale.title)” is stale. Select it to check the current audio, exclude it or remove it.",
                      systemImage: "exclamationmark.triangle")
            } else if let (first, second) = overlap {
                Label("\(first.title) and \(second.title) overlap on \(first.target). Exclude one to apply the group.",
                      systemImage: "exclamationmark.triangle")
            }
            GroupBox("Audition") {
                VStack(alignment: .leading) {
                HStack {
                    Picker("Audition Scope", selection: $scope) {
                        ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("stagedEdits.scope")
                    Button("Play Original") { launch(.original, entries: audition) }
                        .disabled(!canUse(audition) || working)
                        .accessibilityIdentifier("stagedEdits.original")
                    Button("Play Proposed") { launch(.proposed, entries: audition) }
                        .disabled(!canUse(audition) || StagedEdit.conflict(in: audition) != nil || working)
                        .accessibilityIdentifier("stagedEdits.proposed")
                    Button("Stop") { stop() }
                        .disabled(!working && !auditioning)
                        .accessibilityIdentifier("stagedEdits.stop")
                }
                    HStack {
                        Button("Play Joins") { launch(.joins, entries: audition) }
                            .accessibilityIdentifier("stagedEdits.joins")
                        Button("Play Removed") { launch(.removed, entries: audition) }
                            .accessibilityIdentifier("stagedEdits.removed")
                        Button("Cycle Comparison") {
                            launch(comparison, entries: audition)
                            comparison = comparison == .original ? .proposed : comparison == .proposed ? .removed : .original
                        }.accessibilityIdentifier("stagedEdits.cycle")
                        Button("Play Programme") { launch(.programme, entries: included) }
                            .disabled(!canUse(included) || conflict != nil)
                            .accessibilityIdentifier("stagedEdits.programme")
                    }.disabled(working || !canUse(audition) || StagedEdit.conflict(in: audition) != nil)
                }
            }
            if let timeline = model.source.timeline { versions(timeline.project.reviewVersions) }
            if working { ProgressView("Preparing audio…").controlSize(.small) }
            if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
            Divider()
            HStack {
                Spacer()
                if model.source.waveform != nil {
                    Button("Keep Editable") {
                        stop()
                        do {
                            try model.keepEditable()
                            selectedID = state.selectedID
                            status = "Editing one track. Apply the list, then save as an editable project."
                        } catch { status = error.localizedDescription }
                    }.disabled(working || !model.canKeepEditable)
                        .accessibilityIdentifier("stagedEdits.editable")
                        .help("Keep all-channel cuts and gain changes editable in a mono or stereo project.")
                }
                Button("Close") { state.isReviewing = false }
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("stagedEdits.close")
                Button("Apply Included Edits") { launch(.apply, entries: included) }
                    .disabled(!canUse(included) || conflict != nil || working)
                    .accessibilityIdentifier("stagedEdits.apply")
            }
        }
        .padding(16)
        .frame(width: 650)
        .background(ReviewNudgeSurface(step: step, replay: replay))
        .shortcutScope(Self.scope)
        .onAppear {
            if state.repairCentre { scope = .selected }
            selectedID = state.selectedID ?? state.entries.first?.id
            versionID = model.source.timeline?.project.reviewVersions.last?.id
        }
        .onChange(of: selectedID) {
            comparison = .original
            nudgeDelta = 0
            guard state.selectedID != selectedID else { return }
            state.selectedID = selectedID
            model.saveReview()
        }
        .onChange(of: model.source.revision) {
            stop()
            model.synchronize()
            selectedID = state.selectedID
            versionID = model.source.timeline?.project.reviewVersions.last?.id
        }
        .onChange(of: scope) { stop() }
        .task(id: auditioning) {
            guard auditioning else { return }
            while player.player.isRunning {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let completed = announcement
            stop()
            status = completed.isEmpty ? "Audition finished." : completed
            if !completed.isEmpty {
                (model.source.waveform?.speech ?? model.source.timeline?.speech)?.speak(completed)
            }
        }
        .onDisappear { stop(); state.repairCentre = false }
        .task(id: scanID) {
            guard let scanID else { return }
            defer { if self.scanID == scanID { working = false } }
            do {
                let message = try await model.scanRepairs(repair)
                selectedID = state.selectedID
                status = message
                (model.source.waveform?.speech ?? model.source.timeline?.speech)?.speak(message)
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
        .task(id: request?.id) {
            guard let request else { return }
            await run(request)
        }
    }

    private func appliedRow(_ edit: StagedEdits.Receipt) -> some View {
        let title = "\(edit.title) · \(edit.operation) · \(edit.target)"
        return Label(title, systemImage: "checkmark")
    }

    private var saveHint: String {
        if model.source.timeline != nil {
            return "Save keeps this list in the project. Only Apply Included Edits changes the mix."
        }
        return UserDefaults.standard.bool(forKey: WaveformSession.preference)
            ? "Save writes the current audio. Closing a saved file keeps this list on this Mac."
            : "Save writes the current audio. Closing the file discards this list unless you remember waveform sessions."
    }

    private func summary(_ proposal: StagedEditProjection, conflicting: Bool) -> String {
        if state.entries.isEmpty { return "No pending edits · " + time(model.source.duration) }
        let count = "\(included.count.formatted()) of \(state.entries.count.formatted()) included"
        guard !conflicting, included.count == current.count else { return count + " · Review needed" }
        let before = model.source.duration
        let after = model.source.timeline.map { proposal.timelineLength($0.project) } ?? proposal.waveformLength(before)
        let delta = before > after ? "−" + (before - after).formatted() + (before - after == 1 ? " frame" : " frames") : "Same length"
        return count + " · " + time(after) + " · " + delta
    }

    private func targetLabel(_ target: StagedEditProjection.Target) -> String {
        switch target {
        case .channel(let channel): "Channel " + String(channel + 1)
        case .track(let id): model.source.timeline?.project.tracks.first(where: { $0.id == id })?.name ?? "Missing track"
        }
    }

    private func detail(_ edit: StagedEdit, proposal: StagedEditProjection,
                        overlap: (StagedEdit, StagedEdit)?) -> String {
        var parts = [edit.operation, edit.target]
        if !edit.channels.isEmpty, !edit.target.hasPrefix("Channel"), edit.target != "All channels" {
            let label = edit.channels.count == 1 ? "Channel " : "Channels "
            parts.append(label + edit.channels.map { String($0 + 1) }.joined(separator: ", "))
        }
        parts.append("Source \(time(edit.range.lowerBound))–\(time(edit.range.upperBound))")
        parts.append("Frames " + String(edit.range.lowerBound) + "–" + String(edit.range.upperBound))
        if let frames = edit.crossfade { parts.append("Crossfade " + frames.formatted() + " frames") }
        if let first = edit.originalRange, first != edit.range {
            parts.append("Original " + time(first.lowerBound) + "–" + time(first.upperBound))
        }
        if edit.revision != model.source.revision {
            parts.insert("Stale", at: 0)
        } else if edit.included, let overlap {
            if edit.id == overlap.0.id || edit.id == overlap.1.id { parts.insert("Overlap", at: 0) }
        } else if edit.included {
            let positions = proposal.positions(for: edit)
            for (start, targets) in positions.sorted(by: { $0.key < $1.key }) {
                let label = positions.count > 1 ? targets.map(targetLabel).sorted().joined(separator: ", ") + " " : ""
                if edit.shiftsAudio {
                    parts.append(label + "Join at " + time(start))
                } else if start == edit.range.lowerBound {
                    parts.append(label + "Same time")
                } else {
                    parts.append(label + "Result " + time(start) + "–" + time(start + edit.range.count))
                }
            }
        }
        parts.append(edit.included ? "Included" : "Excluded")
        return parts.joined(separator: " · ")
    }

    private func recheck() {
        guard !working, !model.busy, model.source.ready, let audio = model.source.waveform?.clip,
              let index = state.entries.firstIndex(where: { $0.id == selectedID && $0.revision != audio.sampleIdentity }) else { return }
        stop()
        do {
            state.entries[index] = try state.entries[index].rechecked(in: audio)
            scope = .selected
            status = "Checked the same frames on the current audio. Listen before including this edit."
        } catch {
            status = "These frames or channels no longer exist. Remove this edit and mark the passage again."
        }
        model.source.waveform?.speech.speak(status)
    }

    private func time(_ frame: Int) -> String { EditorTime.string(frame: frame, rate: model.source.rate) }

    private func canUse(_ entries: [StagedEdit]) -> Bool {
        model.source.ready && !model.busy && !entries.isEmpty && entries.allSatisfy { $0.revision == model.source.revision }
    }

    private func setIncluded(_ value: Bool) {
        guard let index = state.entries.firstIndex(where: { $0.id == selectedID }) else { return }
        stop()
        state.entries[index].included = value
        model.saveReview()
    }

    private func removeSelected() {
        guard let index = state.entries.firstIndex(where: { $0.id == selectedID }) else { return }
        stop()
        state.entries.remove(at: index)
        selectedID = state.entries.indices.contains(index) ? state.entries[index].id : state.entries.last?.id
        state.selectedID = selectedID
        model.saveReview()
    }

    private func auditionRange(_ entries: [StagedEdit]) -> Range<Int>? {
        guard let start = entries.map(\.range.lowerBound).min(), let end = entries.map(\.range.upperBound).max() else { return nil }
        let length = model.source.duration
        guard start <= length, end <= length else { return nil }
        // Add half a second of listening context on each side of the outermost edit. Clamp it to the source
        // so a boundary edit can still be auditioned.
        let lead = Int((model.source.rate * 0.5).rounded())
        return (start - min(lead, start))..<(end + min(lead, length - end))
    }

    private func launch(_ operation: Operation, entries: [StagedEdit]) {
        guard canUse(entries) else { return }
        stop()
        model.stopPreview()
        if let waveform = model.source.waveform {
            if waveform.canPerform(.stop) { waveform.halt(at: waveform.audiblePosition) }
        } else {
            model.source.stop()
        }
        status = ""
        working = true
        request = .init(operation: operation, entries: entries)
    }

    private func run(_ request: Request) async {
        defer { if self.request?.id == request.id { working = false } }
        guard canUse(request.entries) else { return }
        let source = model.source
        let original: EditComparison.Candidate
        if let waveform = source.waveform { original = .waveform(waveform.clip) }
        else if let timeline = source.timeline { original = .project(timeline.project) }
        else { return }
        do {
            // Both audition and Apply operate on a captured snapshot. Recheck its revision after rendering before
            // sending samples to playback or committing the edit.
            let candidate = request.operation == .original ? original : try await StagedEditRender.build(original, applying: request.entries)
            try Task.checkCancellation()
            guard canUse(request.entries) else { throw ToolFailure.problem("The source changed during the review.") }
            if request.operation == .apply {
                try apply(candidate, to: source, original: original, entries: request.entries)
                return
            }
            let audio: AudioClip
            let unavailable = source.timeline?.unavailablePlugins ?? []
            switch request.operation {
            case .removed, .joins:
                audio = try await StagedEditRender.sequence(original: original, proposed: candidate,
                    edits: request.entries, removed: request.operation == .removed,
                    padding: Int((model.source.rate * 0.5).rounded()), unavailable: unavailable)
            case .programme:
                guard candidate.duration > 0 else { throw AudioEditError.invalidRange }
                audio = try await StagedEditRender.audition(candidate, range: 0..<candidate.duration, unavailable: unavailable)
            case .proposed, .original:
                guard var interval = auditionRange(request.entries) else { throw AudioEditError.invalidRange }
                if request.operation == .proposed {
                    let shortened = max(0, original.duration - candidate.duration)
                    interval = interval.lowerBound..<max(interval.lowerBound, interval.upperBound - shortened)
                }
                guard !interval.isEmpty else { throw AudioEditError.invalidRange }
                audio = try await StagedEditRender.audition(candidate, range: interval, unavailable: unavailable)
            case .apply: return
            }
            try Task.checkCancellation()
            guard canUse(request.entries) else { throw ToolFailure.problem("The source changed during the review.") }
            let editor: AnyObject
            if let waveform = source.waveform { editor = waveform }
            else if let timeline = source.timeline { editor = timeline }
            else { return }
            try EditAuditions.shared.start(audio, with: player, for: editor)
            auditioning = true
            let description = switch request.operation {
            case .original: "Playing original."
            case .removed: "Playing removed audio."
            case .joins: "Playing joins."
            default: "Playing proposed audio."
            }
            status = description + " Programme length " + time(candidate.duration) + "."
        } catch is CancellationError {
        } catch { if !Task.isCancelled { status = error.localizedDescription } }
    }

    private func apply(_ candidate: EditComparison.Candidate, to source: AnalysisSource,
                       original: EditComparison.Candidate, entries: [StagedEdit]) throws {
        switch (candidate, original) {
        case (.waveform(let audio), .waveform(let before)):
            // Check marker metadata as well as the source revision. A waveform sample identity can survive a cue
            // or named-range edit.
            guard let waveform = source.waveform,
                  waveform.clip.cuePoints == before.cuePoints,
                  waveform.clip.namedRanges == before.namedRanges else {
                throw ToolFailure.problem("The audio or markers changed during the review.")
            }
            let first = min(audio.frameCount, entries.map(\.range.lowerBound).min() ?? waveform.position)
            waveform.change(to: audio, playhead: first, selected: first..<first, name: "Apply Staged Edits")
        case (.project(var project), .project(let before)):
            // Keep the complete source arrangement, with bypassed decisions,
            // before the normal commit prunes media that is no longer audible.
            try project.recordApplication(from: before, entries: state.entries, selected: selectedID)
            guard let timeline = source.timeline, timeline.commit(project, action: "Apply Staged Edits") else {
                throw ToolFailure.problem(source.timeline?.errorMessage ?? "The staged edits could not be applied.")
            }
        default: throw AudioEditError.invalidRange
        }
        // Move entries into receipts only after the active editor accepts the candidate. A failed apply
        // leaves the proposed edits available for another attempt.
        state.receipts.append(contentsOf: entries.map(StagedEdits.Receipt.init))
        let applied = Set(entries.map(\.id))
        state.entries.removeAll { applied.contains($0.id) }
        selectedID = state.entries.first?.id
        let message = entries.count == 1 ? "Applied 1 edit." : "Applied \(entries.count.formatted()) edits."
        status = message
        model.synchronize()
        model.status = message
    }

    private var repairControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.source.selection.isEmpty ? "Whole source · selected channels or tracks" : "Marked audio · selected channels or tracks")
                .foregroundStyle(.secondary)
            HStack {
                Toggle("Clicks", isOn: $repair.clicks).accessibilityIdentifier("stagedEdits.clicks")
                Toggle("Clipped peaks", isOn: $repair.clipping).accessibilityIdentifier("stagedEdits.clipping")
                Text("dBFS")
                TextField("Impulse threshold in dBFS", value: $repair.threshold, format: .number)
                    .frame(width: 58).accessibilityIdentifier("stagedEdits.threshold")
                Text("Tolerance %")
                TextField("Tolerance percent", value: $repair.tolerance, format: .number)
                    .frame(width: 58).accessibilityIdentifier("stagedEdits.tolerance")
                Button("Find Repairs") {
                    stop()
                    working = true
                    scanID = UUID()
                }.disabled(!model.source.canScanRepairs || (!repair.clicks && !repair.clipping))
                    .accessibilityIdentifier("stagedEdits.scan")
            }.toggleStyle(.checkbox)
        }.disabled(working || model.busy)
    }

    private func stop() {
        scanID = nil
        announcement = ""
        request = nil
        working = false
        EditAuditions.shared.stop(using: player)
        auditioning = false
    }
}

private extension StagedEditsView {
    var index: Int? { state.entries.firstIndex { $0.id == selectedID } }

    var navigation: some View {
        HStack {
            Text(state.entries.isEmpty ? "No pending edits" : "Edit " + String((index ?? -1) + 1) + " of " + String(state.entries.count))
                .monospacedDigit()
            Button("Previous") { move(-1) }
                .disabled((index ?? 0) < 1)
                .accessibilityIdentifier("stagedEdits.previous")
            Button("Next") { move(1) }
                .disabled((index ?? 0) >= state.entries.count - 1)
                .accessibilityIdentifier("stagedEdits.next")
            Spacer()
            Button("Accept and Next") { setIncluded(true); move(1) }
                .accessibilityIdentifier("stagedEdits.accept")
            Button("Bypass and Next") { setIncluded(false); move(1) }
                .accessibilityIdentifier("stagedEdits.skip")
        }.disabled(index == nil || working)
    }

    func move(_ offset: Int) {
        guard let index, state.entries.indices.contains(index + offset) else { return }
        stop()
        selectedID = state.entries[index + offset].id
        scope = .selected
        status = "Edit " + String(index + offset + 1) + ". " + detail(state.entries[index + offset], proposal: projection, overlap: conflict)
        (model.source.waveform?.speech ?? model.source.timeline?.speech)?.speak(status)
    }

    @ViewBuilder var adjustment: some View {
        if let selected, selected.adjustable {
            HStack {
                ForEach(ReviewNudge.allCases.filter { !$0.rolls }, id: \.self) { command in
                    Button(command.label) { if step(command) { replay() } }
                        .accessibilityIdentifier(command.name)
                        .help("Move this boundary one frame. Hold its shortcut and release to hear the result.")
                }
                Button("Reset Bounds") {
                    guard let index, let original = selected.originalRange else { return }
                    stop()
                    state.entries[index].range = original
                    model.saveReview()
                }
                .disabled(selected.originalRange == nil || selected.originalRange == selected.range)
                .accessibilityIdentifier("stagedEdits.reset")
            }.disabled(!canUse([selected]) || working)
            HStack {
                ForEach(ReviewNudge.allCases.filter(\.rolls), id: \.self) { command in
                    Button(command.label) { if step(command) { replay() } }
                        .accessibilityIdentifier(command.name)
                        .help("Move both boundaries together by one frame.")
                }
                if selected.shiftsAudio, selected.track != nil {
                    Text("Crossfade frames")
                    TextField("Crossfade frames", value: Binding(get: { selected.crossfade ?? 0 }, set: { value in
                        guard let index else { return }
                        stop()
                        state.entries[index].crossfade = value == 0 ? nil : value
                        model.saveReview()
                    }), format: .number.grouping(.never))
                        .accessibilityIdentifier("stagedEdits.fade")
                        .frame(width: 86)
                    Text("0 for a straight cut").foregroundStyle(.secondary)
                }
            }.disabled(!canUse([selected]) || working)
            if case .gain = selected.action {
                HStack {
                    Text("Gain (dB)")
                    TextField("Gain in decibels", value: Binding(get: { state.gainDB }, set: { state.gainDB = $0 }), format: .number)
                        .frame(width: 86).accessibilityIdentifier("stagedEdits.gain")
                    Button("Set Gain") {
                        stop()
                        for i in state.entries.indices where scope == .included ? state.entries[i].included : state.entries[i].id == selectedID {
                            if case .gain = state.entries[i].action { state.entries[i].action = .gain(state.gainDB) }
                        }
                        model.saveReview()
                    }.disabled(!TimelineRegion.gainRange.contains(state.gainDB) || working || !canUse(audition))
                        .accessibilityIdentifier("stagedEdits.setGain")
                    Text(scope == .included ? "All included gain edits" : "Selected gain edit")
                }
            }
        }
    }

    func step(_ command: ReviewNudge) -> Bool {
        guard let index, let selected, canUse([selected]), !working else { return false }
        stop()
        guard state.entries[index].move(command, limit: model.source.duration) else {
            status = "That boundary cannot move further."
            return false
        }
        nudgeDelta += command.delta
        status = detail(state.entries[index], proposal: projection, overlap: conflict)
        model.saveReview()
        return true
    }

    func replay() {
        guard let selected, nudgeDelta != 0 else { return }
        let delta = nudgeDelta
        nudgeDelta = 0
        var entry = selected
        entry.included = true
        launch(.joins, entries: [entry])
        announcement = String(delta) + (abs(delta) == 1 ? " frame." : " frames.")
    }

    @ViewBuilder func versions(_ versions: [ProjectEditReview.Version]) -> some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Version name", text: $versionName).accessibilityIdentifier("stagedEdits.versionName")
                Button("Save Version") {
                    model.checkpoint(versionName.trimmingCharacters(in: .whitespacesAndNewlines))
                    versionID = model.source.timeline?.project.reviewVersions.last?.id
                    versionName = ""
                }.disabled(versionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("stagedEdits.saveVersion")
            }
            if !versions.isEmpty {
                HStack {
                    Picker("Saved Version", selection: $versionID) {
                        Text("Choose a version").tag(UUID?.none)
                        ForEach(Array(versions.enumerated()), id: \.element.id) { number, version in
                            Text(String(number + 1) + ". " + version.name).tag(Optional(version.id))
                        }
                    }.accessibilityIdentifier("stagedEdits.version")
                    Button("Restore Version") {
                        guard let versionID else { return }
                        stop()
                        do {
                            try model.restoreVersion(versionID)
                            selectedID = state.selectedID
                            status = "Restored the arrangement and edit list. Undo returns to the previous version."
                        } catch { status = error.localizedDescription }
                    }.disabled(versionID == nil).accessibilityIdentifier("stagedEdits.restore")
                }
            }
            if model.source.timeline?.project.appliedReview != nil {
                Button("Reopen Applied Edits") {
                    stop()
                    do {
                        try model.reopenEdits()
                        selectedID = state.selectedID
                        status = "Source restored. Revise or bypass individual decisions, then apply the list again."
                    } catch { status = error.localizedDescription }
                }.accessibilityIdentifier("stagedEdits.reopen")
            }
            if let timeline = model.source.timeline {
                Toggle("Keep the last 50 project edits", isOn: Binding(
                    get: { timeline.project.keepsEditHistory }, set: timeline.setEditHistory
                )).accessibilityIdentifier("stagedEdits.history")
                .helpTag("Save automatic versions with this project. Turning this off keeps existing versions.")
            }
            Text("Project versions retain source recordings. Audio exports contain the applied mix only.")
                .font(.callout).foregroundStyle(.secondary)
        }.disabled(working || model.source.timeline?.canManageVersions != true || model.busy)
    }
}
