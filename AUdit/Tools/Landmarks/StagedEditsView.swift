import SwiftUI

struct StagedEditsView: View {
    private enum Scope: String, CaseIterable, Identifiable {
        case selected = "Selected Edit", included = "All Included Edits"
        var id: Self { self }
    }

    private enum Operation { case original, proposed, apply }

    private struct Request: Identifiable {
        let id = UUID()
        let operation: Operation
        let entries: [StagedEdit]
    }

    static let scope = "Review Staged Edits"
    static let shortcutTargets = Set([
        ("scope", "Audition Scope", "Activate"), ("list", "Staged Edits", "Focus"),
        ("include", "Include Selected Edit", "Activate"), ("remove", "Remove Selected Edit", "Activate"),
        ("original", "Play Original", "Activate"), ("proposed", "Play Proposed", "Activate"),
        ("stop", "Stop", "Activate"), ("apply", "Apply Included Edits", "Activate"), ("close", "Close", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: "stagedEdits." + $0.0, action: $0.2, label: $0.1) })

    let model: AnalysisWorkspace
    @State private var scope: Scope = .included
    @State private var selectedID: UUID?
    @State private var request: Request?
    @State private var status = ""
    @State private var working = false
    @State private var auditioning = false
    @State private var player = AuditionPlayback()

    private var state: StagedEdits { model.stagedEdits }
    private var selected: StagedEdit? { state.entries.first(where: { $0.id == selectedID }) }
    private var included: [StagedEdit] { state.entries.filter(\.included) }
    private var audition: [StagedEdit] { scope == .included ? included : selected.map { [$0] } ?? [] }
    private var conflict: (StagedEdit, StagedEdit)? { StagedEdit.conflict(in: included) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            List(selection: $selectedID) {
                ForEach(state.entries) { edit in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(edit.title, systemImage: edit.included ? "checkmark.circle" : "circle").fontWeight(.medium)
                        Text(detail(edit)).font(.callout).foregroundStyle(.secondary)
                    }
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
            .frame(minHeight: 155)
            HStack {
                Toggle("Include Selected Edit", isOn: Binding(get: { selected?.included == true }, set: { setIncluded($0) }))
                    .disabled(selected == nil || working)
                    .accessibilityIdentifier("stagedEdits.include")
                Button("Remove Selected Edit") { removeSelected() }
                    .disabled(selected == nil || working)
                    .accessibilityIdentifier("stagedEdits.remove")
            }.accessibilityElement(children: .contain).accessibilityLabel("Included edits")
            if let (first, second) = conflict {
                Label("\(first.title) and \(second.title) overlap on \(first.target). Exclude one to apply the group.",
                      systemImage: "exclamationmark.triangle")
            // Show a stale-plan error before offering an audition range. Staged coordinates belong
            // to the captured source revision.
            } else if included.contains(where: { $0.revision != model.source.revision }) {
                Label("The audio changed after these edits were staged. Remove them and stage findings from the current audio.",
                      systemImage: "exclamationmark.triangle")
            } else if let interval = auditionRange(included) {
                let count = included.count == 1 ? "1 edit" : "\(included.count.formatted()) edits"
                Text("Reviewing \(count) from \(time(interval.lowerBound)) to \(time(interval.upperBound)).")
                    .foregroundStyle(.secondary)
            }
            GroupBox("Audition") {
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
            }
            if working { ProgressView("Preparing audio…").controlSize(.small) }
            if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
            Divider()
            HStack {
                Spacer()
                Button("Close") { state.isReviewing = false }
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("stagedEdits.close")
                Button("Apply Included Edits") { launch(.apply, entries: included) }
                    .disabled(!canUse(included) || conflict != nil || working)
                    .accessibilityIdentifier("stagedEdits.apply")
            }
        }
        .padding(16)
        .frame(width: 610)
        .frame(minHeight: 360)
        .shortcutScope(Self.scope)
        .onAppear { selectedID = state.entries.first?.id }
        .onChange(of: model.source.revision) { stop() }
        .onChange(of: scope) { stop() }
        .task(id: auditioning) {
            guard auditioning else { return }
            while player.player.isRunning {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            stop()
            status = "Audition finished."
        }
        .onDisappear { stop() }
        .task(id: request?.id) {
            guard let request else { return }
            await run(request)
        }
    }

    private func appliedRow(_ edit: StagedEdits.Receipt) -> some View {
        let title = "\(edit.title) · \(edit.operation) · \(edit.target)"
        return Label(title, systemImage: "checkmark")
    }

    private func detail(_ edit: StagedEdit) -> String {
        var parts = [edit.operation, edit.target, "\(time(edit.range.lowerBound))–\(time(edit.range.upperBound))"]
        if edit.shiftsAudio {
            parts.append("Moves later target audio earlier by \(time(edit.range.count))")
        }
        if !edit.included { parts.append("Excluded") }
        return parts.joined(separator: " · ")
    }

    private func time(_ frame: Int) -> String { EditorTime.string(frame: frame, rate: model.source.rate) }

    private func canUse(_ entries: [StagedEdit]) -> Bool {
        model.source.ready && !model.busy && !entries.isEmpty && entries.allSatisfy { $0.revision == model.source.revision }
    }

    private func setIncluded(_ value: Bool) {
        guard let index = state.entries.firstIndex(where: { $0.id == selectedID }) else { return }
        stop()
        state.entries[index].included = value
    }

    private func removeSelected() {
        guard let id = selectedID else { return }
        stop()
        state.entries.removeAll { $0.id == id }
        selectedID = state.entries.first?.id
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
            guard var interval = auditionRange(request.entries) else { throw AudioEditError.invalidRange }
            if request.operation == .proposed, case .waveform(let clip) = original {
                // A full-channel ripple shortens the proposed waveform. Adjust the audition's end to hear the same
                // trailing material, while partial-channel cuts keep the original file length.
                let shortened = request.entries.filter { $0.shiftsAudio && $0.channels.count == clip.channelCount }
                    .reduce(0) { $0 + $1.range.count }
                interval = interval.lowerBound..<max(interval.lowerBound, interval.upperBound - shortened)
            }
            let audio = try await StagedEditRender.audition(candidate, range: interval, unavailable: source.timeline?.unavailablePlugins ?? [])
            try Task.checkCancellation()
            guard canUse(request.entries) else { throw ToolFailure.problem("The source changed during the review.") }
            let editor: AnyObject
            if let waveform = source.waveform { editor = waveform }
            else if let timeline = source.timeline { editor = timeline }
            else { return }
            try EditAuditions.shared.start(audio, with: player, for: editor)
            auditioning = true
            status = request.operation == .original ? "Playing original." : "Playing proposed audio."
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
        case (.project(let project), .project):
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

    private func stop() {
        request = nil
        working = false
        EditAuditions.shared.stop(using: player)
        auditioning = false
    }
}
