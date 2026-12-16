import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, editing, transport, display, shortcuts, accessibility, analysis
    case devices, recording, files, templates, effects, generators, storage

    var id: Self { self }
    var title: String {
        switch self {
        case .devices: "Audio Devices & Monitoring"
        case .files: "Files & Export"
        case .templates: "Multitrack & Templates"
        case .effects: "Effects & Plug-ins"
        case .storage: "Storage & Recovery"
        default: rawValue.capitalized
        }
    }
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
    var query = ""
    var changedOnly = false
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
    var title: String { project == nil ? pane.title : "Project Settings — " + pane.title }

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
        guard panes.contains(pane) else { return }
        if project != nil, let setting, ProjectPreferenceSchema.shared.contains(setting.key) {
            ApplicationActions.showSettings(pane, setting: setting.key)
            return
        }
        revealTask?.cancel()
        let switching = self.pane != pane
        if switching { retainPosition() }
        self.pane = pane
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
            } else if switching {
                await Task.yield()
                guard !Task.isCancelled else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                self.restorePosition()
            }
            if window.isVisible { InterfaceShortcuts.shared.discoverOpenWindows() }
        }
    }

    // Try the accessibility identifier for the requested setting first, then look for a
    // prerequisite if the requested control is currently unavailable.
    private func focus(_ entry: SettingEntry, in window: NSWindow) {
        guard let view = window.contentView else { return }
        var queue: [Any] = [view]
        var fallbackElement: AnyObject?
        let fallback: String?
        switch entry.key {
        case "takesFolder", "scratchFolder", "exportOutputFolder": fallback = entry.key + ".choose"
        case "shortcutLibrary.v1": fallback = "Preset"
        case "recordTempo": fallback = "recordCountIn"
        case let key where key.hasPrefix("meter"): fallback = MeterProfileSettings.fallback(for: key, in: defaults)
        case QuickRecordingPresets.libraryKey: fallback = "quickRecording.newPreset"
        case "newProjectRate": fallback = "Starting template"
        case EditStatusWindow.refreshKey, EditStatusWindow.unitsKey: fallback = EditStatusWindow.enabledKey
        default:
            if let format = entry.encoder, let option = entry.option {
                let settings = EncoderSettings.defaults(for: format, in: defaults)
                fallback = option.prerequisite(in: settings)?.id ?? option.id
            } else if let format = entry.encoder {
                switch format {
                case .wave, .aiff, .alac: fallback = "encoder.sampleFormat"
                case .flac: fallback = "encoder.flac.compression"
                case .mp3: fallback = "encoder.mp3.mode"
                case .aac, .opus, .vorbis: fallback = "encoder.bitrate"
                }
            } else {
                fallback = SettingsFocus.fallback(for: entry.key)
            }
        }
        var visited = Set<ObjectIdentifier>()
        while !queue.isEmpty {
            let item = queue.removeFirst() as AnyObject
            // The hosted accessibility tree can lead back to an already visited object.
            // Track identities so the search stays finite.
            guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
            let label = AUditControlString(item, "AXDescription")
            let id = AUditControlString(item, "AXIdentifier")
            if id == entry.key || (id != "search." + entry.key && label.localizedCaseInsensitiveCompare(entry.label) == .orderedSame) {
                _ = AUditPerformAccessibilityAction(item, "AXScrollToVisible")
                if SettingsFocus.focus(item, in: window) { return }
            }
            if let fallback, id == fallback || label == fallback { fallbackElement = item }
            queue.append(contentsOf: AUditControlChildren(item))
        }
        // Use the fallback only after checking all candidates for the requested control,
        // which may appear later in the accessibility tree.
        if let fallbackElement {
            _ = AUditPerformAccessibilityAction(fallbackElement, "AXScrollToVisible")
            _ = SettingsFocus.focus(fallbackElement, in: window)
        }
    }

    // Reset the option's own encoder value when possible. Clearing an entire encoder record
    // for one field would also lose the other defaults.
    func reset(_ entries: [SettingEntry]) {
        let entries = entries.filter { !$0.isLibrary }
        guard !entries.isEmpty else { return }
        undoReset = project?.restoration(for: entries) ?? applicationRestoration(for: entries)
        if let project {
            project.reset(entries)
            revision += 1
            resetRevision += 1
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
            default: defaults.removeObject(forKey: entry.key)
            }
        }
        if entries.contains(where: { $0.key == "recoveryDelay" }), defaults === UserDefaults.standard { NSDocumentController.shared.autosavingDelay = 60 }
        if entries.contains(where: { $0.key == PlaybackChannelMode.key }), defaults === UserDefaults.standard { PlaybackOutput.shared.refreshChannelMode() }
        revision += 1
        resetRevision += 1
    }
}

private struct SettingsContent: View {
    @Bindable var model: SettingsNavigation
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedPane: SettingsPane?

    private var entries: [SettingEntry] {
        _ = model.revision
        return SettingEntry.catalogue(in: model.defaults).filter { model.includes($0) }
    }
    private var filtering: Bool { model.changedOnly || !model.query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var results: [SettingEntry] {
        entries.filter { $0.matches(model.query) && (!model.changedOnly || model.changed($0)) }
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Search settings", text: $model.query)
                    .focused($searchFocused)
                    .onSubmit { if let first = results.first { model.show(first.pane, setting: first) } }
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("settings.search")
                Toggle("Show changed settings", isOn: $model.changedOnly).toggleStyle(.checkbox)
                if filtering, let key = model.reveal?.key, let entry = entries.first(where: { $0.key == key }) {
                    HStack {
                        Button("Back to Results") { searchFocused = true }
                            .accessibilityIdentifier("settingReview.back")
                        Spacer()
                        Button("Help", systemImage: "questionmark.circle") { entry.showHelp() }
                            .labelStyle(.iconOnly).accessibilityIdentifier("settingReview.help")
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if filtering {
                                if results.isEmpty { Text("No matching settings").foregroundStyle(.secondary).padding(8) }
                                ForEach(results) { entry in
                                    Button {
                                        model.show(entry.pane, setting: entry)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(entry.label)
                                            Text(entry.location).font(.caption.weight(.medium))
                                            Text(model.source(entry)).foregroundStyle(.secondary).font(.caption)
                                            if let requirement = model.missingRequirement(entry) {
                                                Text(requirement).font(.caption.weight(.medium))
                                            }
                                            if let value = entry.summary(in: model.defaults, shortcuts: model.shortcuts) {
                                                Text(value).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading).padding(5).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityIdentifier("search." + entry.key)
                                }
                            } else {
                                ForEach(model.panes) { pane in
                                    Button { model.show(pane) } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: pane.symbol).frame(width: 20)
                                            Text(pane.title)
                                        }.frame(maxWidth: .infinity, alignment: .leading).padding(7)
                                            .background(model.pane == pane ? Color.accentColor.opacity(0.20) : Color.clear,
                                                        in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityLabel(pane.title)
                                        .focusable()
                                        .focused($focusedPane, equals: pane)
                                        .onMoveCommand { direction in
                                            guard direction == .up || direction == .down else { return }
                                            focusedPane = model.move(from: pane, by: direction == .up ? -1 : 1)
                                        }
                                        .accessibilityIdentifier(pane.shortcutID)
                                        .accessibilityAddTraits(model.pane == pane ? .isSelected : [])
                                        .id(pane)
                                }
                            }
                        }
                    }
                    .onChange(of: filtering ? nil : model.pane, initial: true) { _, pane in
                        if let pane { proxy.scrollTo(pane) }
                    }
                    .onChange(of: focusedPane) {
                        if !filtering, let focusedPane { proxy.scrollTo(focusedPane) }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                        if !filtering { proxy.scrollTo(model.pane) }
                    }
                }
            }.padding(12).frame(width: 220).background(.bar)
            Divider()
            VStack(spacing: 0) {
                model.pane.content(defaults: model.defaults, shortcuts: model.shortcuts, project: model.project != nil)
                    .id("\(model.pane.rawValue).\(model.resetRevision)")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                        // AppKit keeps the field editor alive through a resize.
                        // Reveal its bounds without changing first responder.
                        guard let scroll = model.paneScrollView, let content = scroll.documentView,
                              let editor = model.window?.firstResponder as? NSView,
                              editor.isDescendant(of: content) else { return }
                        content.scrollToVisible(content.convert(editor.bounds, from: editor).insetBy(dx: 0, dy: -6))
                    }
                Divider()
                HStack {
                    Button("Review…") { model.sheet = .review }.accessibilityIdentifier("settingReview.open")
                    if model.project != nil {
                        Button("Transfer…") { model.sheet = .transfer }.accessibilityIdentifier("settingReview.transfer")
                    }
                    Spacer()
                    Button("Undo Reset", systemImage: "arrow.uturn.backward") { model.restoreReset() }
                        .labelStyle(.iconOnly).help("Undo Reset").disabled(model.undoReset == nil)
                        .accessibilityIdentifier("settingReview.undo")
                    let changed = model.resettable(entries)
                    Menu("Reset Setting") {
                        ForEach(changed) { entry in Button(entry.label) { model.requestReset([entry]) } }
                    }.fixedSize().disabled(changed.isEmpty)
                    Button("Reset Section") { model.requestReset(changed) }.disabled(changed.isEmpty)
                }.padding(10)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .defaultAppStorage(model.defaults)
        .environment(\.accessibilityEnabled, true)
        .environment(\.settingsReveal, model.reveal)
        .environment(model)
        .sheet(item: $model.sheet, onDismiss: {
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        navigation.window = window
        window.identifier = .init(project == nil ? "AUdit.Surface.AUdit Settings" : "AUdit.Surface.Project Settings")
        window.title = navigation.title
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let host = NSHostingController(rootView: SettingsContent(model: navigation))
        host.sizingOptions = []
        window.contentViewController = host
        window.contentMinSize = .init(width: 760, height: 400)
        window.setContentSize(.init(width: 900, height: 620))
        window.center()
    }
    required init?(coder: NSCoder) { nil }
}
