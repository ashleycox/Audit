import AppKit

/// A window owns its search field and its actions. In particular, a project
/// toolbar must never resolve an action via the last active document.
@MainActor final class SettingsToolbar: NSObject, NSToolbarDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    /// Search terms can be shortcuts, filenames or fragments of option
    /// names. Keep them literal and avoid synchronously waiting for AppKit's
    /// data detectors when Return transfers focus to the result. Give
    /// Search its own editor so other fields keep their text checking.
    private final class SearchCell: NSSearchFieldCell {
        private lazy var editor: NSTextView = {
            let editor = NSTextView()
            editor.isFieldEditor = true
            return editor
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }

        override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
            let configured = super.setUpFieldEditorAttributes(textObj)
            (configured as? NSTextView)?.enabledTextCheckingTypes = 0
            return configured
        }
    }

    // Let AppKit configure this cell as a normal editable search field.
    private final class SearchField: NSSearchField {
        override class var cellClass: AnyClass? {
            get { SearchCell.self }
            set { super.cellClass = newValue }
        }
    }

    private static let transfer = NSToolbarItem.Identifier("settingReview.transfer")
    private static let reset = NSToolbarItem.Identifier("settingReview.resetMenu")
    private static let filter = NSToolbarItem.Identifier("Show changed settings")
    private static let search = NSToolbarItem.Identifier("settings.search")
    private let model: SettingsNavigation
    var speech: EditorSpeech
    private let field = SearchField(frame: NSRect(x: 0, y: 0, width: 192, height: 24))
    private let filterButton = NSButton()
    private let resetItem = NSMenuToolbarItem(itemIdentifier: reset)

    init(model: SettingsNavigation) {
        self.model = model
        speech = EditorSpeech(defaults: model.defaults)
        super.init()
        model.toolbar = self
    }

    func install(in window: NSWindow) {
        let bar = NSToolbar(identifier: "AUdit.Settings")
        bar.delegate = self
        bar.displayMode = .iconOnly
        bar.allowsUserCustomization = false
        window.toolbarStyle = .unified
        window.toolbar = bar
        reflectFilter()
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        var items: [NSToolbarItem.Identifier] = [.flexibleSpace]
        if model.project != nil { items.append(Self.transfer) }
        return items + [Self.reset, Self.filter, Self.search]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = id == Self.reset ? resetItem : NSToolbarItem(itemIdentifier: id)
        item.autovalidates = false
        item.target = self
        switch id {
        case Self.search:
            item.label = "Search settings"
            field.placeholderString = item.label
            field.setAccessibilityLabel(item.label)
            // AppKit can expose the search cell as the editable element
            // in the toolbar. Keep its name after the prompt disappears.
            field.cell?.setAccessibilityLabel(item.label)
            field.setAccessibilityHelp("Use the arrow keys to browse results. Press Return to open a setting.")
            field.setAccessibilityIdentifier(id.rawValue)
            field.delegate = self
            field.sendsSearchStringImmediately = true
            field.widthAnchor.constraint(equalToConstant: 192).isActive = true
            item.view = field
            item.visibilityPriority = .user
        case Self.transfer:
            item.label = "Transfer Settings…"
            item.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)
            item.action = #selector(transfer)
        case Self.reset:
            item.label = "Settings Actions"
            item.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
            resetItem.menu = NSMenu(title: item.label)
            menuNeedsUpdate(resetItem.menu)
            resetItem.menu.delegate = self
            resetItem.showsIndicator = true
        case Self.filter:
            item.label = model.project == nil ? "Show changed settings" : "Show project overrides"
            filterButton.setButtonType(.toggle)
            filterButton.bezelStyle = .toolbar
            filterButton.title = item.label
            filterButton.imagePosition = .imageOnly
            filterButton.setAccessibilityLabel(item.label)
            filterButton.setAccessibilityIdentifier(id.rawValue)
            filterButton.target = self
            filterButton.action = #selector(toggleFilter)
            item.view = filterButton
        default:
            return nil
        }
        item.toolTip = item.label
        return item
    }

    func reflectFilter() {
        // Do not replace the field editor's marked text or its insertion
        // point when an input method is composing the current search.
        if field.stringValue != model.query, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = model.query
        }
        filterButton.state = model.changedOnly ? .on : .off
        let symbol = model.changedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
        filterButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    @discardableResult func focusSearch() -> Bool {
        guard let window = model.window, field.window === window else { return false }
        field.selectText(nil)
        return field.currentEditor() != nil
    }

    func controlTextDidChange(_ notification: Notification) {
        model.query = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Leave composition, insertion and ordinary text movement to the
        // field editor. Arrow keys preview results without replacing text.
        guard model.filtering, model.sheet == nil, !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            highlight(next: selector == #selector(NSResponder.moveDown(_:)))
        case #selector(NSResponder.insertNewline(_:)):
            let matches = model.results
            if let entry = matches.first(where: { $0.key == model.highlightedMatch }) ?? matches.first {
                model.show(entry.pane, setting: entry)
            } else {
                speech.speak("No matching settings")
            }
        default: return false
        }
        return true
    }

    private func highlight(next: Bool) {
        let matches = model.results
        guard !matches.isEmpty else {
            speech.speak("No matching settings")
            return
        }
        let last = matches.count - 1
        let index: Int
        if let current = matches.firstIndex(where: { $0.key == model.highlightedMatch }) {
            index = min(last, max(0, current + (next ? 1 : -1)))
        } else {
            index = next ? 0 : last
        }
        let entry = matches[index]
        model.highlightedMatch = entry.key
        // Focus stays in Search, so the table's selection alone will not
        // announce the newly highlighted result to a screen reader.
        let value = entry.summary(in: model.defaults, shortcuts: model.shortcuts)
        speech.speak([entry.label, entry.location, value, "\(index + 1) of \(matches.count)"]
            .compactMap { $0 }.joined(separator: ", "))
    }

    @objc func toggleFilter() { model.changedOnly.toggle() }
    @objc func compare() { model.sheet = .review }
    @objc func transfer() { if model.project != nil { model.sheet = .transfer } }

    /// Build from the current pane when the menu opens. Reset Section
    /// includes settings outside the current search, but excludes warnings,
    /// saved items and inherited values.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let changed = model.resettable(model.entries)
        let individual = NSMenu(title: "Reset Setting")
        for entry in changed.sorted(by: { $0.label.localizedStandardCompare($1.label) == .orderedAscending }) {
            let item = individual.addItem(withTitle: entry.label, action: #selector(resetOne(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.key
        }
        let settings = menu.addItem(withTitle: individual.title, action: nil, keyEquivalent: "")
        settings.submenu = individual
        settings.isEnabled = !changed.isEmpty
        let section = menu.addItem(withTitle: "Reset Section…", action: #selector(resetSection), keyEquivalent: "")
        section.target = self
        section.isEnabled = !changed.isEmpty
        menu.addItem(.separator())
        let undo = menu.addItem(withTitle: "Undo Reset", action: #selector(undoReset), keyEquivalent: "")
        undo.target = self
        undo.isEnabled = model.undoReset != nil
        menu.addItem(.separator())
        let compare = menu.addItem(withTitle: "Compare Settings…", action: #selector(compare), keyEquivalent: "")
        compare.target = self
    }

    @objc private func resetOne(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String,
              let entry = model.resettable(model.entries).first(where: { $0.key == key }) else { return }
        model.requestReset([entry])
    }

    @objc func resetSection() { model.requestReset(model.resettable(model.entries)) }
    @objc func undoReset() { model.restoreReset() }

    func openResetMenu() -> Bool {
        guard let window = model.window, window.isVisible else { return false }
        let anchor = field.convert(NSPoint(x: 0, y: field.bounds.maxY), to: nil)
        resetItem.menu.popUp(positioning: nil, at: anchor, in: window.contentView)
        return true
    }
}
