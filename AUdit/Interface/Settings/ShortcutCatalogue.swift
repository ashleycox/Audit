import SwiftUI

/// Keep AppKit outline updates outside the row and selection callbacks. The
/// catalogue can grow when another window publishes new shortcut targets.
struct ShortcutCatalogue: NSViewRepresentable {
    struct Row: Equatable {
        let target: ShortcutTarget
        let bindings: String
        let spoken: String
    }

    let rows: [Row]
    @Binding var selection: ShortcutTarget?

    /// NSOutlineView requires stable reference objects for its item identities.
    final class Item: NSObject {
        var row: Row
        init(_ row: Row) { self.row = row }
    }

    final class Cell: NSTableCellView {
        let command = NSTextField(labelWithString: "")
        let keys = NSTextField(labelWithString: "")

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            command.lineBreakMode = .byTruncatingTail
            keys.lineBreakMode = .byTruncatingTail
            keys.alignment = .right
            keys.textColor = .secondaryLabelColor
            keys.setAccessibilityElement(false)
            keys.cell?.setAccessibilityElement(false)
            textField = command
            for field in [command, keys] {
                field.translatesAutoresizingMaskIntoConstraints = false
                addSubview(field)
            }
            command.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            keys.setContentCompressionResistancePriority(.init(500), for: .horizontal)
            NSLayoutConstraint.activate([
                command.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                command.centerYAnchor.constraint(equalTo: centerYAnchor),
                keys.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                keys.centerYAnchor.constraint(equalTo: centerYAnchor),
                keys.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.46),
                command.trailingAnchor.constraint(lessThanOrEqualTo: keys.leadingAnchor, constant: -12)
            ])
        }

        required init?(coder: NSCoder) { nil }
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var items: [Item] = []
        var selection: Binding<ShortcutTarget?>?
        var updating = false

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? items.count : 0 }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { items[index] }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? Item else { return nil }
            let id = NSUserInterfaceItemIdentifier("shortcutRow")
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? Cell ?? Cell(frame: .zero)
            cell.identifier = id
            cell.command.stringValue = item.row.target.title
            // AppKit exposes the field cell as the static-text element.
            // Give it both parts so one VoiceOver stop reads the full binding.
            cell.command.cell?.setAccessibilityValue(item.row.spoken)
            cell.keys.stringValue = item.row.bindings
            cell.toolTip = item.row.spoken
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSOutlineView,
                  items.indices.contains(table.selectedRow) else { return }
            selection?.wrappedValue = items[table.selectedRow].row.target
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let outline = NSOutlineView()
        let column = NSTableColumn(identifier: .init("shortcuts"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.indentationPerLevel = 0
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.headerView = nil
        outline.rowHeight = 26
        outline.style = .inset
        outline.delegate = context.coordinator
        outline.dataSource = context.coordinator
        outline.setAccessibilityIdentifier("shortcutCatalogue")
        outline.setAccessibilityLabel("Commands and shortcuts")
        scroll.documentView = outline
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let outline = scroll.documentView as? NSOutlineView else { return }
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.updating = true
        defer { coordinator.updating = false }
        if coordinator.items.map(\.row) != rows {
            let prior = Dictionary(uniqueKeysWithValues: coordinator.items.map { ($0.row.target, $0) })
            coordinator.items = rows.map { row in
                let item = prior[row.target] ?? Item(row)
                item.row = row
                return item
            }
            outline.reloadData()
        }
        if let index = rows.firstIndex(where: { $0.target == selection }), outline.selectedRow != index {
            outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            outline.scrollRowToVisible(index)
        }
    }
}
