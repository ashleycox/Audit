import SwiftUI

struct AnalysisFindingsView: View {
    static let shortcutTargets: Set<ShortcutTarget> = [
        .init(kind: "control", context: "Audio Analysis", name: "analysis.reviewFilter", action: "Activate", label: "Review State"),
        .init(kind: "control", context: "Audio Analysis", name: "analysis.accept", action: "Activate", label: "Accept"),
        .init(kind: "control", context: "Audio Analysis", name: "analysis.skip", action: "Activate", label: "Skip"),
        .init(kind: "control", context: "Audio Analysis", name: "analysis.dismiss", action: "Activate", label: "Dismiss"),
        .init(kind: "control", context: "Audio Analysis", name: "analysis.revisit", action: "Activate", label: "Revisit"),
        .init(kind: "control", context: "Audio Analysis", name: "analysis.undoDecision", action: "Activate", label: "Undo Decision")
    ]

    @Bindable var model: AnalysisWorkspace
    let beginNaming: (AnalysisFinding) -> Void
    @FocusState private var filterFocused: Bool
    @AccessibilityFocusState private var filterAccessibilityFocused: Bool
    @AccessibilityFocusState private var focusedRow: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Filter").accessibilityHidden(true)
                TextField("Find words or filter findings", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($filterFocused).accessibilityFocused($filterAccessibilityFocused)
                    .accessibilityIdentifier("analysis.find")
                Picker("Show", selection: $model.kind) {
                    Text("All findings").tag(nil as AnalysisKind?)
                    ForEach(AnalysisKind.allCases.filter { kind in kind == model.kind || kind == .word || (kind == .speakerTurn && !model.turns.isEmpty) || model.results.rows.contains(where: { $0.kind == kind }) }, id: \.self) {
                        Text($0.label).tag(Optional($0))
                    }
                }.fixedSize().accessibilityIdentifier("analysis.filter")
                if let row = model.selected, canName(row) {
                    Button("Name Finding…") { beginNaming(row) }
                        .disabled(!canAct).accessibilityIdentifier("analysis.nameFinding")
                }
                if !model.visible.isEmpty {
                    Text(model.visible.count.formatted() + " found").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Picker("Review State", selection: $model.reviewFilter) {
                    Text("All States").tag(nil as FindingReview?)
                    ForEach(FindingReview.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }.fixedSize().accessibilityIdentifier("analysis.reviewFilter")
                Text(model.reviewPosition).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if model.hasFindingFilters, !model.visible.isEmpty {
                    Button("Clear Filters") { model.clearFindingFilters() }.accessibilityIdentifier("analysis.clearFilters")
                }
            }
            if !model.visible.isEmpty || model.canUndoDecision { decisions }
            if model.visible.isEmpty {
                emptyFindings
            } else {
                findingList
            }
            findingActions
        }
        .onChange(of: model.selectedID) { _, id in
            if id == nil, focusedRow != nil {
                focusedRow = nil
                filterFocused = true
                filterAccessibilityFocused = true
            }
        }
    }

    private var decisions: some View {
        HStack {
            Button("Accept") { decide(.keep) }
                .disabled(!model.canSetReview(.keep)).accessibilityIdentifier("analysis.accept")
                .helpTag("Mark as Keep and move to the next unresolved finding.")
            Button("Skip") { model.skipFinding() }
                .disabled(!model.canSkipFinding).accessibilityIdentifier("analysis.skip")
                .helpTag("Leave the status unchanged and move to the next unresolved finding.")
            Button("Dismiss") { decide(.dismissed) }
                .disabled(!model.canSetReview(.dismissed)).accessibilityIdentifier("analysis.dismiss")
                .helpTag("Mark as Dismissed without removing the finding.")
            Button("Revisit") { decide(.toReview) }
                .disabled(!model.canSetReview(.toReview)).accessibilityIdentifier("analysis.revisit")
                .helpTag("Return this finding to To Review.")
            Spacer()
            Button("Undo Decision") { model.undoAnalysis() }
                .disabled(!model.canUndoDecision).accessibilityIdentifier("analysis.undoDecision")
        }.disabled(!canAct)
    }

    private func decide(_ state: FindingReview) {
        if let id = model.selectedID { model.setReview(state, for: id) }
    }

    private var findingList: some View {
        ScrollViewReader { proxy in
            List(model.visible, selection: $model.selectedID) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(EditorTime.string(frame: row.range.lowerBound, rate: model.source.rate))
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        Text(row.title).lineLimit(2)
                        Spacer()
                        // The requested row can belong to a different kind. Switch the filter
                        // before asking the list to focus it.
                        if model.kind != row.kind {
                            Text(row.kind.label).font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: model.reviewStatus(of: row.id).symbol)
                            .helpTag(model.reviewStatus(of: row.id).title)
                    }
                    if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }.padding(.vertical, 2).tag(row.id).id(row.id)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.accessibleTitle(rate: model.source.rate))
                    .accessibilityValue(model.findingValue(row))
                    .accessibilityFocused($focusedRow, equals: row.id)
                    .accessibilityAction(named: "Audition") { model.audition(row) }
                    .accessibilityAction(named: "Select Range") { model.selectedID = row.id; model.place(.both) }
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let row = model.visible.first(where: { ids.contains($0.id) }) {
                    Button("Audition") { model.audition(row) }
                    Button("Move Playhead") { model.selectedID = row.id; model.place(.playhead) }
                    Button("Select Range") { model.selectedID = row.id; model.place(.both) }
                    if row.kind == .overload {
                        Button(EditorCommand.repairClipping.title) { repair(row) }.disabled(!model.canRepairClipping(row))
                    }
                    Divider()
                    Button("Add Marker") { model.addCues([row]) }
                    if canName(row) { Button("Name Finding…") { beginNaming(row) } }
                    Divider()
                    Menu("Review Status") {
                        ForEach(FindingReview.allCases, id: \.self) { review in
                            Button(review.command?.title ?? "Dismiss Finding") { model.setReview(review, for: row.id) }
                                .disabled(model.reviewStatus(of: row.id) == review)
                        }
                    }
                }
            } primaryAction: { ids in
                if canAct, let row = model.visible.first(where: { ids.contains($0.id) }) { model.audition(row) }
            }
            .disabled(!canAct)
            .accessibilityLabel("Analysis findings").accessibilityIdentifier("analysis.findings")
            .accessibilityRotor("Speech and words", entries: model.visible.filter { [.transcript, .word, .speech].contains($0.kind) }, entryLabel: \.title)
            .accessibilityRotor("Speakers and tracks", entries: model.visible.filter { $0.kind == .speakerTurn }, entryLabel: \.title)
            .accessibilityRotor("Sound events", entries: model.visible.filter { $0.kind == .sound }, entryLabel: \.title)
            .accessibilityRotor("Musical sections", entries: model.visible.filter { $0.kind == .section || $0.kind == .phrase }, entryLabel: \.title)
            .accessibilityRotor("Recording problems", entries: model.visible.filter { [.overload, .dropout, .imbalance, .levelChange].contains($0.kind) }, entryLabel: \.title)
            .onChange(of: model.selectedID) { _, id in
                if let id {
                    proxy.scrollTo(id)
                    if focusedRow != nil, focusedRow != id { focusedRow = id }
                }
            }
            .onChange(of: focusedRow) { _, id in if let id { model.selectedID = id } }
        }
    }

    private var findingActions: some View {
        HStack {
            Menu {
                Toggle("Focus on Dialogue", isOn: $model.dialogueFocus)
                    .accessibilityIdentifier("analysis.focusDialogue")
                Button("Loop Finding") { if let row = model.selected { model.audition(row, loop: true) } }
            } label: { Text("Audition") } primaryAction: {
                if let row = model.selected { model.audition(row) }
            }.fixedSize().disabled(model.selected == nil).accessibilityIdentifier("analysis.audition")
            Button("Move Playhead") { model.place(.playhead) }
                .disabled(model.selected == nil).accessibilityIdentifier("analysis.move")
            HStack(spacing: 2) {
                Button("Select Range") { model.place(.both) }
                    .disabled(model.selected == nil).accessibilityIdentifier("analysis.selectRange")
                Menu {
                    Button("Set Start") { model.place(.start) }
                    Button("Set Finish") { model.place(.finish) }
                    Button("Select Range") { model.place(.both) }
                    Divider()
                    Button("Cut Finding Audio") { model.editAudio(.cut) }.disabled(!model.canEditAudio(.cut))
                    Button("Silence Finding Audio") { model.editAudio(.mute) }.disabled(!model.canEditAudio(.mute))
                    Menu("Staged Edits") {
                        ForEach([EditorCommand.chooseStagedRoomTone, .stageFindingCut, .stageFindingRoomTone, .stageFindingRepair]) { command in
                            Button(command.title) { model.stage(command) }
                                .disabled(!model.canStage(command))
                                .accessibilityIdentifier(command.rawValue)
                        }
                    }
                    Button("Censor Finding Audio…") { model.editAudio(.processorCensor) }.disabled(!model.canEditAudio(.processorCensor))
                    if let row = model.selected, row.kind == .overload {
                        Button(EditorCommand.repairClipping.title) { repair(row) }.disabled(!model.canRepairClipping(row))
                    }
                } label: { Label("Edit Range", systemImage: "chevron.down") }
                .labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().helpTag("Edit range and audio")
                .disabled(model.selected == nil).accessibilityIdentifier("analysis.brackets")
            }
            HStack(spacing: 2) {
                Button("Add Marker") { if let row = model.selected { model.addCues([row]) } }
                    .disabled(model.selected == nil).accessibilityIdentifier("analysis.addCue")
                Menu {
                    Button("Add Selected Marker") { if let row = model.selected { model.addCues([row]) } }
                        .disabled(model.selected == nil)
                    Button("Name Finding…") { if let row = model.selected { beginNaming(row) } }
                        .disabled(model.selected.map(canName) != true)
                    Button("Add All Shown…") { model.pendingCues = model.visible }
                } label: { Label("Add Markers", systemImage: "chevron.down") }
                .labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().helpTag("Marker options")
                .disabled(model.visible.isEmpty).accessibilityIdentifier("analysis.cues")
            }
        }.fixedSize(horizontal: true, vertical: false).disabled(!canAct)
    }

    private var canAct: Bool { model.current && !model.busy }

    private func repair(_ finding: AnalysisFinding) {
        model.selectedID = finding.id
        AnalysisWindows.perform(.repairClipping, document: model.source.document)
    }

    private func canName(_ row: AnalysisFinding) -> Bool {
        [.section, .segment, .phrase, .chapter].contains(row.kind)
    }

    private var emptyFindings: some View {
        VStack(spacing: 8) {
            if model.hasFindingFilters {
                Label("No matching findings", systemImage: "line.3.horizontal.decrease")
                Button("Clear Filters") {
                    model.clearFindingFilters()
                    filterFocused = true
                    filterAccessibilityFocused = true
                }.accessibilityIdentifier("analysis.clearFilters")
            } else {
                Label("No findings", systemImage: "waveform")
                Text("Run an analysis or open a saved analysis file.").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
