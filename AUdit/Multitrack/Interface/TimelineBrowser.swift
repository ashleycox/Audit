import SwiftUI

struct TimelineBrowser: View {
    let session: TimelineSession
    @Bindable var browser: TimelineBrowserState
    @AppStorage(TimelineBrowserState.orderKey) private var order = TimelineBrowserOrder.position
    @AppStorage(TimelineBrowserState.timeKey) private var units = TimelineBrowserTime.time
    @AppStorage(TimelineBrowserState.rotorKey) private var showsRotors = true
    @Namespace private var rotorNamespace
    @FocusState private var keyboardFocus: Control?
    @AccessibilityFocusState private var accessibilityFocus: Control?

    private enum Control: Hashable {
        case search, filter, results, row(TimelineBrowserEntry.ID), close, go, audition, stop, select, settings
    }

    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("timelineBrowser.search", "Search Clips & Markers", "Focus"),
        ("timelineBrowser.clear", "Clear Filters", "Activate"),
        ("timelineBrowser.show", "Show", "Activate"),
        ("timelineBrowser.results", "Clips & Markers Results", "Focus"),
        ("timelineBrowser.close", "Close Browser", "Activate"),
        ("timelineBrowser.go", "Go to Start", "Activate"),
        ("timelineBrowser.audition", "Audition", "Activate"),
        ("timelineBrowser.stop", "Stop Audition", "Activate"),
        ("timelineBrowser.select", "Select Clip Range", "Activate"),
        ("timelineBrowser.settings", "Clip Settings…", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Multitrack", name: $0.0, action: $0.2, label: $0.1) })

    private var rows: [TimelineBrowserEntry] {
        TimelineBrowserEntry.visible(session.browserEntries, query: browser.query, filter: browser.filter, order: order)
    }

    var body: some View {
        let rows = rows
        let selection = Binding<TimelineBrowserEntry.ID?>(
            // Preserve the remembered ID across search changes, but expose a selection only if the
            // row is currently visible.
            get: { if let id = browser.selectedID, rows.contains(where: { $0.id == id }) { id } else { nil } },
            set: { if let id = $0 { browser.selectedID = id } }
        )
        let selected = browser.selectedID.flatMap { id in rows.first { $0.id == id } }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Clips & Markers").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close Browser") { session.closeBrowser() }
                    .accessibilityIdentifier("timelineBrowser.close")
                    .helpTag("Close Clips & Markers and return focus to the timeline.")
                    .focused($keyboardFocus, equals: .close)
                    .accessibilityFocused($accessibilityFocus, equals: .close)
            }
            HStack {
                TextField("Search Clips & Markers", text: $browser.query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search Clips & Markers")
                    .accessibilityIdentifier("timelineBrowser.search")
                    .helpTag("Search clip names, marker names, tracks, folders or states such as Locked.")
                    .focused($keyboardFocus, equals: .search)
                    .accessibilityFocused($accessibilityFocus, equals: .search)
                    .onSubmit { if !rows.isEmpty { focusResults(rows) } }
                if !rows.isEmpty || (browser.query.isEmpty && browser.filter == .all) {
                    ClearListFilter(identifier: "timelineBrowser.clear", label: "Clear Filters") {
                        browser.query = ""
                        browser.filter = .all
                        focusSearch()
                    }
                    .disabled(browser.query.isEmpty && browser.filter == .all)
                }
                Picker("Show", selection: $browser.filter) {
                    ForEach(TimelineBrowserFilter.allCases, id: \.self) { filter in Text(filter.title).tag(filter) }
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("timelineBrowser.show")
                .helpTag("Show clips, markers, or both in the results.")
                .focused($keyboardFocus, equals: .filter)
                .accessibilityFocused($accessibilityFocus, equals: .filter)
            }
            if rows.isEmpty {
                if browser.query.isEmpty && browser.filter == .all {
                    Text("There are no clips or markers in this project.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptySearchResults(message: "No matching clips or markers.", identifier: "timelineBrowser.clear",
                                       scope: "Multitrack", label: "Clear Filters") {
                        browser.query = ""
                        browser.filter = .all
                        focusSearch()
                    }
                }
            } else {
                results(rows, selection: selection)
            }
            ViewThatFits(in: .horizontal) {
                HStack { navigationActions(selected); editingActions(selected) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) {
                    HStack { navigationActions(selected) }
                    HStack { editingActions(selected) }
                }
            }
        }
        .padding(12)
        .onChange(of: browser.focusRequest, initial: true) { _, _ in
            switch browser.focus {
            case .search: focusSearch()
            case .list:
                if rows.isEmpty { focusSearch() }
                else { focusResults(rows) }
            }
        }
        .onChange(of: keyboardFocus) { _, _ in trackFocus() }
        .onChange(of: accessibilityFocus) { _, control in
            if case .row(let id) = control { browser.selectedID = id }
            trackFocus()
        }
    }

    private func results(_ rows: [TimelineBrowserEntry], selection: Binding<TimelineBrowserEntry.ID?>) -> some View {
        ScrollViewReader { proxy in
            let list = List(rows, selection: selection) { entry in row(entry).tag(entry.id).id(entry.id) }
                .listStyle(.inset)
                .accessibilityLabel("Clips & Markers Results")
                .accessibilityIdentifier("timelineBrowser.results")
                .helpTag("Browse the results with the arrow keys. Select an action below the list to use the current result.")
                .focused($keyboardFocus, equals: .results)
                .accessibilityFocused($accessibilityFocus, equals: .results)
                .contextMenu(forSelectionType: TimelineBrowserEntry.ID.self) { selection in
                    if let id = selection.first, let entry = session.browserEntry(id) {
                        rowMenu(entry)
                    }
                }
                .onChange(of: accessibilityFocus) { _, control in
                    if case .row(let id) = control { proxy.scrollTo(id) }
                }
                .task(id: browser.focusRequest) {
                    // Restore the saved row after the native list installs its scrollable content.
                    await Task.yield()
                    guard !Task.isCancelled, let id = selection.wrappedValue else { return }
                    proxy.scrollTo(id, anchor: .center)
                }

            if showsRotors {
                list
                    .accessibilityRotor("Clips") {
                        ForEach(rows.filter(\.isClip)) { entry in
                            AccessibilityRotorEntry(Text(entry.nameAndLocation), id: entry.id, in: rotorNamespace) { proxy.scrollTo(entry.id) }
                        }
                    }
                    .accessibilityRotor("Markers") {
                        ForEach(rows.filter { !$0.isClip }) { entry in
                            AccessibilityRotorEntry(Text(entry.nameAndLocation), id: entry.id, in: rotorNamespace) { proxy.scrollTo(entry.id) }
                        }
                    }
            } else {
                list
            }
        }
    }

    private func row(_ entry: TimelineBrowserEntry) -> some View {
        let start = units.text(entry.start, rate: session.rate)
        let bounds = entry.finish.map {
            start + "–" + units.text($0, rate: session.rate) + " · Duration " + units.text($0 - entry.start, rate: session.rate)
        } ?? start
        let startDescription = units.spoken(entry.start, rate: session.rate)
        let spokenBounds = entry.finish.map {
            "Start \(startDescription), finish \(units.spoken($0, rate: session.rate)), length \(units.spoken($0 - entry.start, rate: session.rate))"
        } ?? "Position \(startDescription)"
        let qualifications = ([entry.location] + entry.states).joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.name).lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.kind).font(.caption).foregroundStyle(.secondary)
            }
            Text(qualifications).lineLimit(2).foregroundStyle(.secondary)
            Text(bounds).monospacedDigit().lineLimit(2)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.nameAndLocation)
        .accessibilityValue(([spokenBounds] + entry.states).joined(separator: ", "))
        .helpTag(([entry.nameAndLocation, spokenBounds] + entry.states).joined(separator: ". "))
        .accessibilityFocused($accessibilityFocus, equals: .row(entry.id))
        .accessibilityRotorEntry(id: entry.id, in: rotorNamespace)
        .accessibilityActions {
            if session.canGoToBrowserEntry(entry) {
                Button("Go to Start") { session.goToBrowserEntry(entry) }
            }
            if session.canAuditionBrowserEntry(entry) {
                Button("Audition") { session.auditionBrowserEntry(entry) }
            }
            if session.canSelectBrowserEntry(entry) {
                Button("Select Clip Range") { session.selectBrowserEntry(entry) }
            }
            if session.browserClipSettingsTarget(entry) != nil {
                Button("Clip Settings…") { session.openBrowserClipSettings(entry) }
            }
        }
    }

    @ViewBuilder private func rowMenu(_ entry: TimelineBrowserEntry) -> some View {
        Button("Go to Start") { session.goToBrowserEntry(entry) }
            .disabled(!session.canGoToBrowserEntry(entry))
            .helpTag("Move the playhead to the clip start or marker position.")
        Button("Audition") { session.auditionBrowserEntry(entry) }
            .disabled(!session.canAuditionBrowserEntry(entry))
            .helpTag("Listen without moving the editing playhead or brackets.")
        Button("Select Clip Range") { session.selectBrowserEntry(entry) }
            .disabled(!session.canSelectBrowserEntry(entry))
            .helpTag("Target the clip’s track and set both brackets to its bounds.")
        Button("Clip Settings…") { session.openBrowserClipSettings(entry) }
            .disabled(session.browserClipSettingsTarget(entry) == nil)
            .helpTag("Open the clip’s gain, fades and frame positions.")
    }

    @ViewBuilder private func navigationActions(_ entry: TimelineBrowserEntry?) -> some View {
        Button("Go to Start") { if let entry { session.goToBrowserEntry(entry) } }
            .disabled(entry.map(session.canGoToBrowserEntry) != true)
            .accessibilityIdentifier("timelineBrowser.go")
            .helpTag("Move the playhead to the clip start or marker position.")
            .focused($keyboardFocus, equals: .go).accessibilityFocused($accessibilityFocus, equals: .go)
        Button("Audition") { if let entry { session.auditionBrowserEntry(entry) } }
            .disabled(entry.map(session.canAuditionBrowserEntry) != true)
            .accessibilityIdentifier("timelineBrowser.audition")
            .helpTag("Listen without moving the editing playhead or brackets.")
            .focused($keyboardFocus, equals: .audition).accessibilityFocused($accessibilityFocus, equals: .audition)
        Button("Stop Audition") { session.stopBrowserAudition() }
            .disabled(!session.auditioningBrowserEntry)
            .accessibilityIdentifier("timelineBrowser.stop")
            .helpTag("End the clip or marker audition.")
            .focused($keyboardFocus, equals: .stop).accessibilityFocused($accessibilityFocus, equals: .stop)
    }

    @ViewBuilder private func editingActions(_ entry: TimelineBrowserEntry?) -> some View {
        Button("Select Clip Range") { if let entry { session.selectBrowserEntry(entry) } }
            .disabled(entry.map(session.canSelectBrowserEntry) != true)
            .accessibilityIdentifier("timelineBrowser.select")
            .helpTag("Target the clip’s track and set both brackets to its bounds.")
            .focused($keyboardFocus, equals: .select).accessibilityFocused($accessibilityFocus, equals: .select)
        Button("Clip Settings…") { if let entry { session.openBrowserClipSettings(entry) } }
            .disabled(entry.flatMap(session.browserClipSettingsTarget) == nil)
            .accessibilityIdentifier("timelineBrowser.settings")
            .helpTag("Open the clip’s gain, fades and frame positions.")
            .focused($keyboardFocus, equals: .settings).accessibilityFocused($accessibilityFocus, equals: .settings)
    }

    private func focusSearch() {
        keyboardFocus = .search
        accessibilityFocus = .search
    }

    private func focusResults(_ rows: [TimelineBrowserEntry]) {
        keyboardFocus = .results
        if browser.selectedID == nil { browser.selectedID = rows.first?.id }
        if let id = browser.selectedID, rows.contains(where: { $0.id == id }) { accessibilityFocus = .row(id) }
        else { accessibilityFocus = .results }
    }

    private func trackFocus() {
        browser.retainsFocus = keyboardFocus != nil || accessibilityFocus != nil
    }
}
