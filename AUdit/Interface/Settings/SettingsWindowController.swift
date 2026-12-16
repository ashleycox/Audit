import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, editing, transport, display, shortcuts, accessibility, analysis
    case devices, recording, files, templates, effects, generators, storage

    var id: Self { self }
    // Keep the original pane identifiers for stored window positions, deep
    // links, shortcut layouts and projects. The sidebar groups related forms.
    static let categories: [Self] = [
        .general, .editing, .transport, .recording, .devices,
        .display, .files, .effects, .accessibility, .shortcuts
    ]

    var category: Self {
        switch self {
        case .templates: .general
        case .analysis: .editing
        case .generators: .effects
        case .storage: .files
        default: self
        }
    }

    var sections: [Self] { Self.allCases.filter { $0.category == category } }

    var title: String {
        switch self {
        case .transport: "Playback"
        case .display: "Appearance"
        case .devices: "Audio"
        case .templates: "New Documents"
        case .shortcuts: "Keyboard Shortcuts"
        default: rawValue.capitalized
        }
    }

    var path: String { self == category ? title : category.title + " → " + title }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .editing: "waveform"
        case .transport: "playpause"
        case .display: "rectangle.split.3x1"
        case .shortcuts: "keyboard"
        case .analysis: "waveform.badge.magnifyingglass"
        case .accessibility: "accessibility"
        case .devices: "hifispeaker.2"
        case .recording: "mic"
        case .files: "square.and.arrow.up"
        case .templates: "rectangle.stack"
        case .effects: "slider.horizontal.3"
        case .generators: "waveform.path"
        case .storage: "externaldrive"
        }
    }
    var shortcutID: String {
        switch self {
        case .transport, .generators: "settings." + rawValue
        default: symbol
        }
    }
    @MainActor @ViewBuilder func content(defaults: UserDefaults, shortcuts: ShortcutStore, project: Bool = false) -> some View {
        switch self {
        case .general: GeneralSettings(defaults: defaults, shortcuts: shortcuts, includesShortcuts: !project)
        case .analysis: AnalysisSettings().defaultAppStorage(defaults)
        case .editing: EditingSettings()
        case .transport: TransportSettings()
        case .display: DisplaySettings(defaults: defaults)
        case .shortcuts: ShortcutPreferences(store: shortcuts)
        case .accessibility: AccessibilitySettings(defaults: defaults)
        case .devices: DeviceSettings(defaults: defaults)
        case .recording: RecordingSettings(defaults: defaults).defaultAppStorage(defaults)
        case .files: FilesExportSettings(defaults: defaults)
        case .templates: TemplateSettings(defaults: defaults)
        case .effects: EffectsSettings(defaults: defaults)
        case .generators: GeneratorSettings(defaults: defaults)
        case .storage: StorageSettings(defaults: defaults)
        }
    }
}

@MainActor @Observable final class SettingsNavigation {
    let defaults: UserDefaults
    let shortcuts: ShortcutStore
    var pane: SettingsPane
    // The highlighted search match is separate from the setting in the
    // detail pane. Browsing results must not open another settings window.
    var highlightedMatch: String?
    var query = "" { didSet { filterChanged() } }
    var changedOnly = false { didSet { filterChanged() } }

    private func filterChanged() {
        highlightedMatch = nil
        toolbar?.reflectFilter()
    }

    @ObservationIgnored weak var toolbar: SettingsToolbar?
    // Expansion is a navigation choice in this window. Searching or looking
    // at a project should never create an override or change another pane.
    var expandedGroups = Set<SettingsGroup>()
    // Returning to a pane should expose the same profile the editor was
    // changing. These selectors have no effect on recording or metering,
    // so keep them with the scroll positions, outside the defaults domain.
    var warningProfile = RecordingWarningOptions.Use.waveform
    var meterSignal = MeterProfile.Signal.source
    var revision = 0
    @ObservationIgnored var offsets: [SettingsPane: CGFloat] = [:]
    var resetRevision = 0
    var sheet: SettingsSheet?
    var pendingReset: [SettingEntry] = []
    var undoReset: (@MainActor () -> Void)?
    var pendingReveal: SettingEntry?
    private(set) var reveal: SettingsReveal?

    // Project tools must never fall back to the last active application window,
    // even if this project was closed while a menu or save sheet was open.
    private(set) weak var owner: TimelineSession?
    var ownerWindow: NSWindow? {
        guard let owner, let document = owner.analysisDocument,
              document.activeTimeline === owner else { return nil }
        return document.windowControllers.first?.window
    }

    func attach(_ session: TimelineSession?) {
        guard let project, project === session?.preferences else {
            owner = nil
            return
        }
        owner = session
    }
    weak var window: NSWindow?
    @ObservationIgnored private(set) var revealTask: Task<Void, Never>?
    @ObservationIgnored private var defaultsObserver: NSObjectProtocol?
    let project: ProjectPreferences?
    var panes: [SettingsPane] { SettingsPane.allCases.filter { project == nil || $0 != .shortcuts } }
    var categories: [SettingsPane] { SettingsPane.categories.filter { project == nil || $0 != .shortcuts } }
    var title: String { project == nil ? pane.category.title : "Project Settings — " + pane.category.title }

    /// Search results stay in place while stepping through matches. A direct
    /// command should instead expose the requested category and clear old filters.
    func open(_ pane: SettingsPane, setting: SettingEntry? = nil) {
        guard sheet == nil, panes.contains(setting?.pane ?? pane) else { return }
        query = ""
        changedOnly = false
        show(setting?.pane ?? pane, setting: setting)
    }

    func includes(_ entry: SettingEntry) -> Bool {
        project == nil || (entry.pane != .shortcuts && entry.key != WarningPreference.voiceOverShortcut.rawValue)
    }

    func changed(_ entry: SettingEntry) -> Bool {
        project?.overrides(entry) ?? entry.changed(in: defaults, shortcuts: shortcuts)
    }

    init(defaults: UserDefaults, project: ProjectPreferences? = nil) {
        self.project = project
        if project == nil { SpeechEvent.migrate(in: defaults) }
        self.defaults = defaults
        shortcuts = project != nil || defaults === UserDefaults.standard ? .shared : ShortcutStore(defaults: defaults)
        pane = defaults.string(forKey: "lastSettingsPane").flatMap(SettingsPane.init) ?? .editing
        if project != nil, pane == .shortcuts { pane = .editing }
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision += 1 }
        }
    }

    isolated deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    func show(_ pane: SettingsPane, setting: SettingEntry? = nil) {
        guard panes.contains(pane), sheet == nil else { return }
        highlightedMatch = setting?.key
        if project != nil, let setting, ProjectPreferenceSchema.shared.contains(setting.key) {
            ApplicationActions.showSettings(pane, setting: setting.key)
            return
        }
        revealTask?.cancel()
        let switching = self.pane != pane
        if switching { retainPosition() }
        self.pane = pane
        if let group = setting?.group { expand(group, true) }
        reveal = setting.map { SettingsReveal(key: $0.key) }
        if project == nil { defaults.set(pane.rawValue, forKey: "lastSettingsPane") }
        guard let window else { return }
        window.title = title
        revealTask = Task { @MainActor [weak window] in
            guard let window, !Task.isCancelled else { return }
            window.contentView?.layoutSubtreeIfNeeded()
            if let setting {
                // The receiving form may select a subpane or scroll in response. Yield
                // before looking for the resulting accessibility elements.
                await Task.yield()
                guard !Task.isCancelled else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                self.focus(setting, in: window)
                // AXScrollToVisible can complete before AppKit installs its
                // field editor, especially on a second search in the same
                // pane. Check the final responder after layout has settled.
                await Task.yield()
                guard !Task.isCancelled else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                self.revealResponder(showFollowingRow: setting.prerequisite(in: self.defaults) != nil)
            } else if switching {
                await Task.yield()
                guard !Task.isCancelled else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                self.restorePosition()
            }
            if window.isVisible { InterfaceShortcuts.shared.discoverOpenWindows() }
        }
    }

    /// Opening a header at the foot of a form must reveal some of its
    /// options. Do the minimum scroll. A search or a direct binding scrolls
    /// to its own control instead and supersedes this pending request.
    func setDisclosure(_ group: SettingsGroup, open: Bool) {
        revealTask?.cancel()
        expand(group, open)
        guard open else { return }
        revealTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self, pane == group.pane, expandedGroups.contains(group) else { return }
            window?.contentView?.layoutSubtreeIfNeeded()
            guard let scroll = paneScrollView, let form = scroll.documentView,
                  let bounds = headerBounds(of: group, in: form) else { return }
            reveal(bounds, in: scroll, below: 136)
        }
    }

    /// Keep focus in the same field when a disclosure or resize puts it
    /// outside the viewport. Ignore the search field and the pane selector.
    func revealResponder(showFollowingRow: Bool = false) {
        guard let scroll = paneScrollView, let form = scroll.documentView,
              let editor = window?.firstResponder as? NSView else { return }
        let bounds = form.convert(editor.bounds, from: editor)
        // A hosted picker's native key view sits above the scroll view.
        // Its centre lies inside the form, unlike the toolbar, category
        // list and segmented section selector. Native fields can still
        // need scrolling when they have moved entirely out of view.
        guard editor.isDescendant(of: form) || form.visibleRect.contains(NSPoint(x: bounds.midX, y: bounds.midY)) else { return }
        // Leave room for the setting a prerequisite enables. When the
        // controlling picker is at the bottom of the window, the next row
        // would otherwise appear out of sight as soon as it is enabled.
        reveal(bounds, in: scroll, below: showFollowingRow ? 58 : 0)
    }

    /// An enclosing scroll view can contain hosted rows with their own
    /// scroll views. Move only the outer clip and leave the caret alone.
    private func reveal(_ rect: NSRect, in scroll: NSScrollView, below: CGFloat) {
        guard let form = scroll.documentView, !rect.isEmpty else { return }
        let clip = scroll.contentView
        var bounds = rect
        let extra = min(below, max(0, clip.bounds.height - bounds.height - 12))
        if !form.isFlipped { bounds.origin.y -= extra }
        bounds.size.height += extra
        let target = clip.convert(bounds.insetBy(dx: 0, dy: -6).intersection(form.bounds), from: form)
        guard !target.isEmpty, target.height <= clip.bounds.height else { return }
        let offset = min(0, target.minY - clip.bounds.minY) + max(0, target.maxY - clip.bounds.maxY)
        guard offset != 0 else { return }
        let proposed = clip.bounds.offsetBy(dx: 0, dy: offset)
        clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// Hosted rows need not have native subviews. Resolve their accessible
    /// frames relative to the scrolling document, including offscreen rows.
    func headerBounds(of group: SettingsGroup, in form: NSView) -> NSRect? {
        guard let window, let root = detailView else { return nil }
        var queue: [Any] = [root]
        var visited = Set<ObjectIdentifier>()
        while let item = queue.popLast() as AnyObject? {
            guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
            if AUditControlString(item, "AXIdentifier") == group.shortcutID {
                return form.convert(window.convertFromScreen(AUditControlFrame(item)), from: nil)
            }
            queue.append(contentsOf: AUditControlChildren(item))
        }
        return nil
    }

    /// Ordinary settings update from AppStorage. Replacing the whole form
    /// also removes focus and resets its scroll offset, so rebuild only
    /// the generator form, whose controls maintain editable local drafts.
    func refreshFormAfterReset() {
        guard pane == .generators else { return }
        retainPosition()
        resetRevision += 1
        revealTask?.cancel()
        revealTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            detailView?.layoutSubtreeIfNeeded()
            restorePosition()
        }
    }

    // Reset the option's own encoder value when possible. Clearing an entire encoder record
    // for one field would also lose the other defaults.
    func reset(_ entries: [SettingEntry], reloadForm: Bool = true) {
        let entries = entries.filter { !$0.isLibrary }
        guard !entries.isEmpty else { return }
        undoReset = project?.restoration(for: entries) ?? applicationRestoration(for: entries)
        if let project {
            project.reset(entries)
            revision += 1
            if reloadForm { refreshFormAfterReset() }
            return
        }
        for entry in entries {
            if let format = entry.encoder, let option = entry.option {
                var settings = EncoderSettings.defaults(for: format, in: defaults)
                option.reset(&settings)
                settings.save(in: defaults)
                continue
            }
            switch entry.key {
            case "shortcutLibrary.v1": shortcuts.select(ShortcutPreset.factory.name)
            case QuickRecordingPresets.libraryKey: continue
            case WarningPreference.voiceOverShortcut.rawValue: shortcuts.warnAboutVoiceOverShortcuts = true
            case NavigationDistance.fineEdge.unitKey:
                // Removing just this key revives the legacy implicit percent
                // mode when a saved percentage is present. Keep that amount
                // for future use and explicitly select the factory unit.
                defaults.set(NavigationDistance.fineEdge.initialUnit.rawValue, forKey: entry.key)
            default: defaults.removeObject(forKey: entry.key)
            }
        }
        if entries.contains(where: { $0.key == "recoveryDelay" }), defaults === UserDefaults.standard { NSDocumentController.shared.autosavingDelay = 60 }
        if entries.contains(where: { $0.key == PlaybackChannelMode.key }), defaults === UserDefaults.standard { PlaybackOutput.shared.refreshChannelMode() }
        revision += 1
        if reloadForm { refreshFormAfterReset() }
    }
}

/// Keep the form in its own hosting controller. Selecting another row
/// replaces just the detail, preserving focus and scroll in the sidebar.
private struct SettingsContent: View {
    @Bindable var model: SettingsNavigation

    var body: some View {
        let entries = model.entries
        VStack(spacing: 0) {
            if model.pane.sections.count > 1 {
                Picker("Settings section", selection: Binding(get: { model.pane }, set: { model.show($0) })) {
                    ForEach(model.pane.sections) { section in Text(section.title).tag(section) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.section")
                .fixedSize()
                .padding(.top, 12)
            }
            model.pane.content(defaults: model.defaults, shortcuts: model.shortcuts, project: model.project != nil)
                .id("\(model.pane.rawValue).\(model.resetRevision)")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
            .environment(\.projectSettingRows, model.projectSettingRows(in: entries))
            .environment(\.modifiedSettingsGroups, model.modifiedGroups(in: entries))
            .environment(\.assignedGroupControls, SettingsGroup.assignedControls(in: model.shortcuts))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                model.revealResponder()
            }
            .defaultAppStorage(model.defaults)
            .environment(\.accessibilityEnabled, true)
            .environment(\.settingsReveal, model.reveal)
            .environment(model)
            .sheet(item: $model.sheet, onDismiss: {
                model.pendingReset = []
                if let entry = model.pendingReveal {
                    model.pendingReveal = nil
                    model.show(entry.pane, setting: entry)
                }
            }) { sheet in
                switch sheet {
                case .transfer:
                    if let project = model.project { SettingsTransferView(model: model, project: project) }
                case .review: SettingsReviewView(model: model)
                case .reset: SettingsResetView(model: model)
                }
            }
    }
}

@MainActor final class SettingsWindowController: NSWindowController {
    let navigation: SettingsNavigation
    let settingsToolbar: SettingsToolbar
    func attach(_ session: TimelineSession?) {
        navigation.attach(session)
        if let window {
            // Each pane owns the title. The subtitle follows its project.
            RelatedDocumentWindows.shared.attach(window, to: navigation.owner?.analysisDocument,
                                                 title: "Project Settings", subtitle: true)
        }
    }

    var selectedPane: SettingsPane { navigation.pane }

    init(defaults: UserDefaults = .standard, project: ProjectPreferences? = nil) {
        navigation = SettingsNavigation(defaults: defaults, project: project)
        settingsToolbar = SettingsToolbar(model: navigation)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        navigation.window = window
        window.identifier = .init(project == nil ? "AUdit.Surface.AUdit Settings" : "AUdit.Surface.Project Settings")
        window.title = navigation.title
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let split = NSSplitViewController()
        let sidebarHost = NSHostingController(rootView: SettingsSidebar(model: navigation))
        sidebarHost.sizingOptions = []
        // Use a noncollapsing split item. The list supplies native inset
        // selection without stacking two vibrant sidebar backgrounds.
        let sidebar = NSSplitViewItem(viewController: sidebarHost)
        sidebarHost.view.setAccessibilityLabel("Settings sidebar")
        sidebar.canCollapse = false
        sidebar.minimumThickness = 216
        sidebar.maximumThickness = 320
        sidebar.preferredThicknessFraction = 0.26
        split.addSplitViewItem(sidebar)
        let form = NSHostingController(rootView: SettingsContent(model: navigation))
        form.sizingOptions = []
        let detail = NSSplitViewItem(viewController: form)
        detail.minimumThickness = 536
        split.addSplitViewItem(detail)
        window.contentViewController = split
        settingsToolbar.install(in: window)
        window.contentMinSize = .init(width: 760, height: 400)
        window.setContentSize(.init(width: 900, height: 620))
        window.center()
    }
    required init?(coder: NSCoder) { nil }
}
