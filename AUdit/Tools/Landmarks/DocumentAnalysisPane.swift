import SwiftUI

struct DocumentAnalysisPane: View {
    @Bindable var model: AnalysisWorkspace
    let compact: Bool
    let singleLine: Bool
    @State private var showingStatus = false
    @Namespace private var statusFocus
    @FocusState private var actionsFocused: Bool
    @AccessibilityFocusState private var actionsAccessible: Bool
    @AccessibilityFocusState private var focusedFinding: UUID?
    @FocusState private var findingsFocused: Bool
    @FocusState private var runFocused: Bool
    @AccessibilityFocusState private var runAccessibilityFocused: Bool

    private var document: NSDocument? { model.source.document }
    private var available: Bool { model.current && !model.busy }
    private var filtered: Bool { model.hasFindingFilters }
    private var emptyTitle: String {
        // Distinguish an empty filter result from a source that has no findings, so the user can
        // tell whether changing the filter will help.
        if filtered && !model.results.rows.isEmpty { return "No matching findings" }
        if model.busy { return "Analysing audio" }
        if model.source.timeline?.project.missingMedia.isEmpty == false { return "Missing audio files" }
        if model.source.duration == 0 { return "No audio" }
        if let error = model.operationError { return error == "Cancelled" ? "Analysis cancelled" : "Analysis failed" }
        return model.lastAnalysisMessage == nil ? "No findings yet" : "No findings"
    }
    private var emptyDetail: String {
        if filtered && !model.results.rows.isEmpty { return "Clear the filters to browse all findings." }
        if model.busy { return model.status }
        if model.source.timeline?.project.missingMedia.isEmpty == false { return "Relink the missing files in the project and run the analysis again." }
        if model.source.duration == 0 { return "Import or record audio, then choose Run Analysis." }
        if model.operationError == "Cancelled" { return "Choose Run Analysis to start again." }
        return model.operationError ?? model.lastAnalysisMessage ?? "Choose Run Analysis to find passages in this audio."
    }
    private var canUseFinding: Bool { available && model.selected != nil }
    private var channelCount: Int { model.source.channelCount(track: model.track) }
    private var track: TimelineTrack? { model.source.timeline?.project.tracks.first { $0.id == model.track } }
    private var scope: String {
        let name = model.source.timeline.map { timeline in
            track.map { timeline.trackNames[$0] } ?? "Project mix"
        } ?? "Waveform"
        return [name, model.channel.map(channelName) ?? (channelCount == 1 ? "Mono" : "All channels"),
                model.markedOnly ? "Marked range" : "Full length"].joined(separator: " · ")
    }
    private var canRun: Bool {
        let extent = 0..<(track?.duration ?? model.source.duration)
        return available && !extent.isEmpty && (!model.markedOnly || model.source.selection.overlaps(extent))
    }
    private func channelName(_ channel: Int) -> String {
        channelCount == 2 ? (channel == 0 ? "Left" : "Right") : "Channel " + (channel + 1).formatted()
    }

    var body: some View {
        Group {
            if compact { strip } else { sidebar }
        }
        .controlSize(.small)
        .background(.background.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Analysis pane")
        .accessibilityIdentifier("analysis.pane")
        // Keep an explicit focus request separate from changes to the results. When the compact strip has no
        // list row to receive focus, route keyboard and accessibility focus to Run Analysis.
        .onChange(of: document?.analysisPresentation?.focusRequest, initial: true) {
            if !compact, let selected = model.selectedID {
                findingsFocused = true
                focusedFinding = selected
            } else {
                runFocused = true
                runAccessibilityFocused = true
            }
        }
        .onChange(of: focusedFinding) { if let focusedFinding { model.selectedID = focusedFinding } }
        // Follow selection changes in the list only if a finding already holds accessibility focus. If
        // filtering removes that row entirely, give focus a reachable control.
        .onChange(of: model.selectedID) { _, id in
            guard !compact else { return }
            if let id {
                if focusedFinding != nil { focusedFinding = id }
            } else if focusedFinding != nil || findingsFocused {
                focusedFinding = nil
                runFocused = true
                runAccessibilityFocused = true
            }
        }
        .onChange(of: model.key) { model.synchronize() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Analysis").font(.headline)
                Spacer()
                windowControls
            }.padding(.horizontal, 12).padding(.vertical, 9)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                scopeMenu
                runMenu
            }.padding(12)
            Divider()
            HStack {
                Text("Findings").font(.subheadline.weight(.semibold))
                Spacer()
                Text(model.reviewPosition).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(2).accessibilityLabel(model.reviewPosition)
            }.padding(.horizontal, 12).padding(.top, 10)
            HStack {
                TextField("Filter findings", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("analysis.pane.filter")
                if filtered {
                    Button("Clear filters", systemImage: "xmark.circle.fill") { model.clearFindingFilters() }
                        .labelStyle(.iconOnly).helpTag("Show all findings").accessibilityIdentifier("analysis.pane.clearFilters")
                }
            }.padding(.horizontal, 12).padding(.vertical, 7)
            if model.visible.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(emptyTitle).fontWeight(.medium)
                    Text(emptyDetail)
                        .foregroundStyle(.secondary)
                }
                .font(.callout).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 12).padding(.top, 8)
            } else {
                ScrollViewReader { proxy in
                    List(model.visible, selection: $model.selectedID) { row in
                        let selected = model.selectedID == row.id
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title).foregroundStyle(Color(nsColor: .labelColor)).lineLimit(2)
                                Text(time(row.range.lowerBound) + " · " + row.kind.label)
                                    .font(.caption.monospacedDigit()).foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            }
                            Spacer(minLength: 0)
                            Image(systemName: model.reviewStatus(of: row.id).symbol)
                                .font(.caption).helpTag(model.reviewStatus(of: row.id).title)
                            if selected { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color(nsColor: .labelColor)) }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor))
                                RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.15))
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                        // Use one finding ID for list selection, scrolling, and accessibility focus. A rebuild can then keep
                        // pointing to the same passage as visible rows change.
                        .tag(row.id).id(row.id)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.accessibleTitle(rate: model.source.rate))
                        .accessibilityValue(model.findingValue(row))
                        .accessibilityFocused($focusedFinding, equals: row.id)
                        .accessibilityAction(named: "Audition") { if available { model.audition(row) } }
                        .accessibilityAction(named: "Select Range") { model.selectedID = row.id; perform(.selectFinding) }
                    }
                    .listStyle(.plain).focused($findingsFocused)
                    .accessibilityLabel("Findings").accessibilityIdentifier("analysis.pane.findings")
                    .onChange(of: model.selectedID) { if let id = model.selectedID { proxy.scrollTo(id) } }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    listen
                    Button("Select Range") { perform(.selectFinding) }
                        .disabled(!canUseFinding).accessibilityIdentifier("analysis.pane.select")
                    Spacer(minLength: 0)
                    more
                }
                if model.busy || model.operationError != nil || !model.results.rows.isEmpty { status }
            }.padding(10)
        }
    }

    private var strip: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !singleLine {
                HStack(spacing: 8) {
                    Text("Analysis").font(.headline)
                    runMenu
                    if let index = model.selectedIndex {
                        Text("\(index + 1)/\(model.visible.count) · \(model.pendingCount) left")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                            .accessibilityLabel(model.reviewPosition)
                    }
                    Spacer(minLength: 0)
                    windowControls
                }
            }
            HStack(spacing: 6) {
                if singleLine { runMenu }
                if model.busy || model.operationError != nil { status }
                // Offer a recovery action directly in the compressed layout when a filter hides the whole list. The
                // full sidebar's filter field is absent at this size.
                else if model.visible.isEmpty && filtered && !model.results.rows.isEmpty {
                    Text("No matching findings").font(.callout)
                    Button("Clear Filters") { model.clearFindingFilters() }
                        .accessibilityIdentifier("analysis.pane.clearFilters")
                }
                else if let row = model.selected {
                    Text(singleLine ? row.title : time(row.range.lowerBound) + "  " + row.title)
                        .font(.callout).lineLimit(1)
                        .helpTag(row.accessibleTitle(rate: model.source.rate))
                        .accessibilityLabel(row.accessibleTitle(rate: model.source.rate))
                        .accessibilityValue(model.findingValue(row))
                } else if model.source.duration == 0 || model.source.timeline?.project.missingMedia.isEmpty == false {
                    Text(emptyTitle).font(.callout).helpTag(emptyDetail).accessibilityHint(emptyDetail)
                } else if model.lastAnalysisMessage != nil { status }
                else { scopeMenu }
                Spacer(minLength: 0)
                if !model.visible.isEmpty {
                    navigation
                    listen
                }
                more
                if singleLine { windowControls }
            }
        }.padding(.horizontal, 10).padding(.vertical, 6)
    }

    private var navigation: some View {
        HStack(spacing: 4) {
            icon(.previousFinding, "chevron.up", enabled: available && (model.selectedIndex ?? model.visible.count) > 0)
            icon(.nextFinding, "chevron.down", enabled: available && (model.selectedIndex ?? -1) + 1 < model.visible.count)
        }
    }

    @ViewBuilder private var status: some View {
        if model.busy {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(model.status).font(.caption).lineLimit(1)
                Button("Cancel") { model.cancel() }.accessibilityIdentifier("analysis.pane.cancel")
            }
        } else {
            Text(model.status).font(.caption).foregroundStyle(.secondary).lineLimit(compact ? 1 : 3)
                .helpTag(model.status).accessibilityLabel(model.status)
        }
    }

    private var scopeMenu: some View {
        Menu {
            if let timeline = model.source.timeline {
                Picker("Source", selection: Binding(get: { model.track }, set: { model.channel = nil; model.track = $0; model.synchronize() })) {
                    Text("Project mix").tag(nil as UUID?)
                    ForEach(timeline.project.tracks) { Text(timeline.trackNames[$0]).tag(Optional($0.id)) }
                }
            }
            Picker("Channels", selection: Binding(get: { model.channel }, set: { model.channel = $0; model.synchronize() })) {
                Text("All channels").tag(nil as Int?)
                ForEach(0..<channelCount, id: \.self) { Text(channelName($0)).tag(Optional($0)) }
            }
            Toggle("Marked range", isOn: $model.markedOnly)
        } label: { Text(scope).lineLimit(1).truncationMode(.middle) }
        .accessibilityLabel("Analysis source").accessibilityValue(scope)
        .accessibilityIdentifier("analysis.pane.scope").helpTag(scope).disabled(model.busy)
    }

    private var runMenu: some View {
        Menu("Run Analysis") {
            ForEach(AnalysisMethod.quickCommands) { command in
                Button(command.title) { perform(command) }.disabled(!canRun)
            }
            Divider()
            Button("More Analyses…") { model.tab = .findings; perform(.browseAnalysis) }
                .disabled(!model.source.ready)
        }.fixedSize().focused($runFocused).accessibilityFocused($runAccessibilityFocused)
            .accessibilityIdentifier("analysis.pane.run")
    }

    private var more: some View {
        Menu {
            if compact {
                scopeMenu
                if filtered {
                    Button("Clear Filters") { model.clearFindingFilters() }
                }
            }
            if model.lastAnalysisMessage != nil || model.operationError != nil {
                Button("Analysis Status…") { showingStatus = true }
                Divider()
            }
            Button(EditorCommand.selectFinding.title) { perform(.selectFinding) }.disabled(!canUseFinding)
            Button(EditorCommand.addFindingCue.title) { perform(.addFindingCue) }.disabled(!canUseFinding)
            Button(EditorCommand.moveToFinding.title) { perform(.moveToFinding) }.disabled(!canUseFinding)
            if model.selected?.kind == .overload {
                Button(EditorCommand.repairClipping.title) { perform(.repairClipping) }.disabled(!model.canRepairClipping())
            }
            Menu("Review Status") {
                ForEach(FindingReview.allCases, id: \.self) { review in
                    Button(review.command?.title ?? "Dismiss Finding") {
                        if let command = review.command { perform(command) }
                        else if let selected = model.selectedID { model.setReview(review, for: selected) }
                    }.disabled(!model.canSetReview(review))
                }
            }.disabled(!canUseFinding)
            Button("Skip Finding") { model.skipFinding() }.disabled(!model.canSkipFinding)
            Button("Undo Decision") { model.undoAnalysis() }.disabled(!model.canUndoDecision)
            Divider()
            Button(EditorCommand.openAnalysisCaptions.title) { perform(.openAnalysisCaptions) }.disabled(!model.source.ready)
            Button(EditorCommand.focusAudioEditor.title) { perform(.focusAudioEditor) }
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Finding actions").accessibilityIdentifier("analysis.pane.actions").helpTag("Finding actions")
        .focused($actionsFocused).accessibilityFocused($actionsAccessible)
        .popover(isPresented: $showingStatus) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Analysis Status").font(.headline)
                Text(model.operationError ?? model.lastAnalysisMessage ?? model.status)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                // Restore only on explicit dismissal. Clicking elsewhere
                // should leave the clicked control in charge of focus.
                Button("Done") {
                    showingStatus = false
                    actionsFocused = true
                    actionsAccessible = true
                }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("analysis.pane.dismissStatus")
                    .prefersDefaultFocus(in: statusFocus)
            }.padding(14).frame(idealWidth: 300, maxWidth: 340)
                .focusScope(statusFocus)
        }
    }

    private var listen: some View {
        let command: EditorCommand = model.previewing ? .stopFindingAudition : .auditionFinding
        return Button { perform(command) } label: {
            if compact { Image(systemName: model.previewing ? "stop.fill" : "play.fill") }
            else { Label(model.previewing ? "Stop" : "Audition", systemImage: model.previewing ? "stop.fill" : "play.fill") }
        }.disabled(!model.previewing && !canUseFinding).helpTag(command.title)
            // Expose the current playback action to VoiceOver with a stable shortcut identifier shared by
            // Audition and Stop.
            .accessibilityLabel(command.title).accessibilityIdentifier("analysis.pane.audition")
    }

    @ViewBuilder private var windowControls: some View {
        icon(.browseAnalysis, "macwindow", enabled: model.source.ready)
        icon(.toggleAnalysisPane, "xmark", enabled: true, title: "Hide Analysis Pane")
    }

    private func icon(_ command: EditorCommand, _ symbol: String, enabled: Bool, title: String? = nil) -> some View {
        Button(title ?? command.title, systemImage: symbol) { perform(command) }
            .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(!enabled)
            .accessibilityIdentifier("analysis.pane." + command.rawValue)
            .helpTag(title ?? command.title)
    }

    private func perform(_ command: EditorCommand) { AnalysisWindows.perform(command, document: document) }
    private func time(_ frame: Int) -> String { EditorTime.string(frame: frame, rate: model.source.rate) }
}
