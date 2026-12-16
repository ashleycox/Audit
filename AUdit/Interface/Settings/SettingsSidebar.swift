import SwiftUI

/// Categories and search matches are selections in the same sidebar. Neither
/// needs a separate Tab stop for every row or a custom arrow-key handler.
struct SettingsSidebar: View {
    let model: SettingsNavigation

    var body: some View {
        Group {
            if model.filtering {
                searchResults
            } else {
                categories
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .environment(\.accessibilityEnabled, true)
    }

    private var categories: some View {
        let selection = Binding<SettingsPane?>(
            get: { model.pane.category },
            set: { pane in
                if let pane, pane != model.pane.category { model.show(pane) }
            }
        )
        return GeometryReader { geometry in
            List(model.categories, selection: selection) { pane in
                Label {
                    Text(pane.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: pane.symbol).accessibilityHidden(true)
                }
                .padding(.vertical, 4)
                .listRowSeparator(.hidden)
                .tag(pane)
            }
            .accessibilityLabel("Settings categories")
            .shortcutField("settings.categories")
            // AppKit can lay out the split view at its original height
            // before applying a smaller window frame. Keep the selected
            // category in view on that pass and on later resizes.
            .task(id: CategoryLayout(size: geometry.size, pane: model.pane)) {
                await Task.yield()
                guard !Task.isCancelled, !model.filtering,
                      let split = model.window?.contentViewController as? NSSplitViewController,
                      let sidebar = split.splitViewItems.first?.viewController.view,
                      let row = model.categories.firstIndex(of: model.pane.category) else { return }
                sidebar.layoutSubtreeIfNeeded()
                guard let list = categoryList(in: sidebar), row < list.numberOfRows else { return }
                // The first Tab stop on opening is the selected category.
                // Never move focus away from a field on a later resize.
                model.window?.initialFirstResponder = list
                list.scrollRowToVisible(row)
            }
        }
    }

    private struct CategoryLayout: Equatable {
        let size: CGSize
        let pane: SettingsPane
    }

    // Limit the search to this split item. The detail pane can have an
    // independent table (Shortcuts) with its own selection and scroll state.
    private func categoryList(in view: NSView) -> NSTableView? {
        if let list = view as? NSTableView { return list }
        for child in view.subviews where !child.isHidden {
            if let list = categoryList(in: child) { return list }
        }
        return nil
    }

    private var searchResults: some View {
        let results = model.results
        let selection = Binding<String?>(
            get: { model.highlightedMatch },
            set: { key in
                if let entry = results.first(where: { $0.key == key }) {
                    model.show(entry.pane, setting: entry)
                }
            }
        )
        // Use a table for the full catalogue. A broad search can match
        // hundreds of rows before the user types the second letter.
        return Table(results, selection: selection) {
            TableColumn("Setting") { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.label).fontWeight(.medium)
                    Text(entry.location).foregroundStyle(.secondary)
                    if let requirement = model.missingRequirement(entry) {
                        Text(requirement)
                    }
                    if let value = entry.summary(in: model.defaults, shortcuts: model.shortcuts) {
                        Text(value).foregroundStyle(.secondary)
                    }
                    if model.project != nil {
                        Text(model.source(entry)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
            }
        }
        // A replacement query can turn two matches into hundreds. Updating
        // that many variable-height rows in place can re-enter AppKit's
        // table delegate. Start each search at the top of a fresh table.
        // Arrow keys and changes to a setting keep the same table and scroll.
        .id(model.query)
        .tableColumnHeaders(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .accessibilityLabel("Matching settings")
        .shortcutField("settings.matches")
        .task(id: model.highlightedMatch) {
            // Wait for the selected row to pick up its variable height.
            await Task.yield()
            guard !Task.isCancelled, model.filtering,
                  let row = results.firstIndex(where: { $0.key == model.highlightedMatch }),
                  let split = model.window?.contentViewController as? NSSplitViewController,
                  let sidebar = split.splitViewItems.first?.viewController.view else { return }
            sidebar.layoutSubtreeIfNeeded()
            guard let list = categoryList(in: sidebar), row < list.numberOfRows else { return }
            list.scrollRowToVisible(row)
        }
        .overlay {
            if results.isEmpty {
                ContentUnavailableView("No matching settings", systemImage: "magnifyingglass")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let entry = results.first(where: { $0.key == model.highlightedMatch }) {
                HStack {
                    Button("Back to Results") { model.toolbar?.focusSearch() }
                        .accessibilityIdentifier("settingReview.back")
                    Spacer()
                    Button("Help", systemImage: "questionmark.circle") { entry.showHelp() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("settingReview.help")
                }
                .padding(12)
            }
        }
    }
}
