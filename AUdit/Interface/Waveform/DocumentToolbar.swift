import AppKit

@MainActor
final class DocumentToolbar: NSObject, NSToolbarDelegate, NSToolbarItemValidation, NSMenuDelegate {
    private final class PresetMenu: NSMenu { var command: EditorCommand? }
    private weak var window: NSWindow?
    private let waveform: Bool
    private var inheritedItems: [NSToolbarItem.Identifier] = []
    private var installing = true
    private var capturePending = false

    init(window: NSWindow, waveform: Bool) {
        self.window = window
        self.waveform = waveform
        super.init()
        let toolbar = NSToolbar(identifier: waveform ? "WaveformToolbar" : "MultitrackToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        if waveform, !UserDefaults.standard.bool(forKey: "updatedWaveformToolbarDefaults") {
            let oldDefaults: [EditorCommand] = [.undo, .redo, .markStart, .markFinish, .changeVolume, .normalize, .noiseReduction]
            if toolbar.itemIdentifiers == oldDefaults.map({ .init($0.rawValue) }) {
                toolbar.itemIdentifiers = toolbarDefaultItemIdentifiers(toolbar)
            }
            UserDefaults.standard.set(true, forKey: "updatedWaveformToolbarDefaults")
        }
        let migration = waveform ? "waveformToolbarAnalysisPane" : "multitrackToolbarAnalysisPane"
        if !UserDefaults.standard.bool(forKey: migration) {
            if toolbar.itemIdentifiers == editingDefaults { toolbar.itemIdentifiers = toolbarDefaultItemIdentifiers(toolbar) }
            UserDefaults.standard.set(true, forKey: migration)
        }
        inheritedItems = toolbar.itemIdentifiers
        if !waveform {
            // AppKit synchronises toolbars by identifier. Read the user's
            // pre-project configuration above, then use an independent bar.
            let independent = NSToolbar(identifier: "ProjectToolbar." + UUID().uuidString)
            independent.delegate = self
            independent.allowsUserCustomization = true
            independent.autosavesConfiguration = false
            independent.displayMode = toolbar.displayMode
            window.toolbar = independent
            independent.itemIdentifiers = inheritedItems
        }
        installing = false
    }

    func restore(_ data: Data?) {
        guard let bar = window?.toolbar else { return }
        let allowed = Set(toolbarAllowedItemIdentifiers(bar))
        var resolved = inheritedItems
        if let data {
            guard let raw = try? JSONDecoder().decode([String].self, from: data) else { return }
            var seen = Set<NSToolbarItem.Identifier>()
            let items = raw.map { NSToolbarItem.Identifier($0) }.filter {
                allowed.contains($0) && ($0 == .space || $0 == .flexibleSpace || seen.insert($0).inserted)
            }
            guard !items.isEmpty || raw.isEmpty else { return }
            resolved = items
        }
        guard bar.itemIdentifiers != resolved else { return }
        installing = true
        defer { installing = false }
        bar.itemIdentifiers = resolved
    }

    func toolbarWillAddItem(_ notification: Notification) { rememberCustomisation() }
    func toolbarDidRemoveItem(_ notification: Notification) { rememberCustomisation() }

    private func rememberCustomisation() {
        guard !installing, !capturePending, !waveform, let timeline, let bar = window?.toolbar else { return }
        capturePending = true
        // Will-add precedes insertion. Read once after the entire move, and
        // only if the same session still owns this particular toolbar.
        Task { @MainActor [weak self, weak timeline, weak bar] in
            guard let self else { return }
            capturePending = false
            guard let bar, bar === window?.toolbar, let timeline, timeline === self.timeline,
                  let preferences = timeline.preferences,
                  let data = try? JSONEncoder().encode(bar.itemIdentifiers.map(\.rawValue)) else { return }
            preferences.defaults.set(data, forKey: WaveformWindowLayout.toolbar)
        }
    }

    private var document: NSDocument? { window?.windowController?.document as? NSDocument }
    private var sound: EditorSession? { (window?.windowController?.document as? SoundDocument)?.session }
    private var timeline: TimelineSession? { (window?.windowController?.document as? NSDocument)?.activeTimeline }
    private var common: [EditorCommand] { [.playPause, .stop, .markStart, .markFinish, .cut, .copy, .paste, .undo, .redo, .zoomIn, .zoomOut, .zoomAll, .record] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        let extra = waveform ? EditorCommand.allCases.filter { definition($0) != nil } : [.editPluginChain, .editMasterChain]
        return (common + extra + [.toggleAnalysisPane, .browseAnalysis, .openAnalysisCaptions]).map { .init($0.rawValue) } + [.space, .flexibleSpace]
    }

    private var editingDefaults: [NSToolbarItem.Identifier] {
        let commands: [EditorCommand] = waveform ? [.undo, .redo, .markStart, .markFinish, .cut, .copy, .paste] : [.undo, .redo, .markStart, .markFinish, .editMasterChain]
        return commands.map { .init($0.rawValue) }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        editingDefaults + [.flexibleSpace, .init(EditorCommand.toggleAnalysisPane.rawValue)]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let command = EditorCommand(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = command.title
        if command == .toggleAnalysisPane { item.visibilityPriority = .high }
        item.paletteLabel = command.title
        item.toolTip = HelpTags.enabled() ? command.helpTagText : nil
        let icons: [EditorCommand: String] = [.toggleAnalysisPane:"sidebar.trailing", .browseAnalysis:"macwindow", .openAnalysisCaptions:"captions.bubble", .undo:"arrow.uturn.backward", .redo:"arrow.uturn.forward", .markStart:"text.alignleft",
            .markFinish:"text.alignright", .changeVolume:"speaker.wave.2", .normalize:"waveform.path", .noiseReduction:"waveform.badge.minus",
            .playPause:"playpause", .stop:"stop", .record:"record.circle", .cut:"scissors", .copy:"doc.on.doc",
            .paste:"document.on.clipboard", .zoomIn:"plus.magnifyingglass", .zoomOut:"minus.magnifyingglass", .zoomAll:"arrow.left.and.right"]
        let image = NSImage(systemSymbolName: icons[command] ?? "slider.horizontal.3", accessibilityDescription: command.title)
        item.image = image
        item.target = self
        item.action = #selector(choose(_:))
        if definition(command) != nil, let image {
            let button = NSButton(image: image, target: self, action: #selector(choose(_:)))
            button.identifier = .init(command.rawValue)
            button.bezelStyle = .texturedRounded
            button.setAccessibilityLabel(command.title)
            let menu = PresetMenu(title: command.title)
            menu.command = command
            menu.delegate = self
            button.menu = menu
            item.view = button
        }
        return item
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        // Toolbar customizations persist the stable command identifiers. Validate each
        // restored item against the document that owns the toolbar.
        guard let command = EditorCommand(rawValue: item.itemIdentifier.rawValue) else { return false }
        item.toolTip = HelpTags.enabled() ? command.helpTagText : nil
        if AnalysisWindows.commands.contains(command) {
            if command == .toggleAnalysisPane {
                let title = command.title(in: document)
                item.label = title
                item.toolTip = HelpTags.enabled() ? title : nil
            }
            return AnalysisWindows.can(command, document: document)
        }
        let enabled = sound?.canPerform(command) ?? timeline?.canPerform(command) ?? false
        (item.view as? NSButton)?.isEnabled = enabled
        return enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let command = (menu as? PresetMenu)?.command, let effect = definition(command) else { return }
        let open = menu.addItem(withTitle: command.title, action: #selector(choose(_:)), keyEquivalent: "")
        open.representedObject = command.rawValue
        open.target = self
        for name in EffectPresetStore.names(for: effect) {
            let item = menu.addItem(withTitle: name, action: #selector(choosePreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
        }
        HelpTags.apply(to: menu)
    }

    @objc private func choosePreset(_ item: NSMenuItem) {
        // A preset choice carries its name separately from the effect command. Open that
        // effect in the toolbar's owning editor.
        guard let name = item.representedObject as? String, let command = (item.menu as? PresetMenu)?.command, let effect = definition(command), let sound, sound.canPerform(command) else { return }
        EffectWindows.show(effect, editor: sound, in: window, presetName: name)
    }

    @objc private func choose(_ sender: Any) {
        let raw = (sender as? NSToolbarItem)?.itemIdentifier.rawValue ?? (sender as? NSButton)?.identifier?.rawValue ?? (sender as? NSMenuItem)?.representedObject as? String
        guard let raw, let command = EditorCommand(rawValue: raw) else { return }
        if AnalysisWindows.commands.contains(command) {
            AnalysisWindows.perform(command, document: document)
            window?.toolbar?.validateVisibleItems()
            return
        }
        if let sound, sound.canPerform(command) { sound.perform(command) }
        else if let timeline, timeline.canPerform(command) {
            if !ApplicationActions.run(command) { _ = timeline.perform(command) }
        }
    }

    private func definition(_ command: EditorCommand) -> EffectDefinition? {
        switch command {
        case .changeVolume: .basic(.gain)
        case .normalize: .basic(.normalize)
        case .noiseReduction: .basic(.noise)
        case .trimSilence: .catalog(.trimSilence)
        default: command.effectDefinition
        }
    }
}
