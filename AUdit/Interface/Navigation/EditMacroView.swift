import SwiftUI

struct EditMacroView: View {
    static let title = "Command Macros"
    static let targets = Set([
        ("saved", "Saved macros", "Activate"), ("new", "New", "Activate"), ("name", "Macro name", "Focus"),
        ("commands", "Macro commands", "Focus"), ("save", "Save Macro", "Activate"),
        ("rehearse", "Rehearse…", "Activate"), ("delete", "Delete Macro", "Activate"), ("close", "Close", "Activate")
    ].map { ShortcutTarget(kind: "control", context: title, name: "macro." + $0.0, action: $0.2, label: $0.1) })

    private static let example = EditMacro(name: "Review breaths", script: "Named Breath\nStage Gain -5")
    @State private var library: [EditMacro]
    @State private var draft: EditMacro
    @State private var status = ""
    @FocusState private var nameFocused: Bool
    @AccessibilityFocusState private var nameAccessible: Bool
    private let save: ([EditMacro]) throws -> Void
    private let close: () -> Void
    private let workspace: AnalysisWorkspace?
    @State private var rehearsal: MacroRehearsal?

    init(library: [EditMacro], workspace: AnalysisWorkspace? = nil, save: @escaping ([EditMacro]) throws -> Void, close: @escaping () -> Void) {
        self.save = save
        self.close = close
        self.workspace = workspace
        _library = State(initialValue: library)
        _draft = State(initialValue: library.first ?? Self.example)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Saved macros", selection: Binding(get: {
                    library.first(where: { $0.id == draft.id })?.id
                }, set: { id in
                    if let entry = library.first(where: { $0.id == id }) { draft = entry; status = "" }
                    else { beginMacro() }
                })) {
                    Text("New macro").tag(UUID?.none)
                    ForEach(library) { entry in Text(entry.name).tag(Optional(entry.id)) }
                }.accessibilityIdentifier("macro.saved")
                Button("New", action: beginMacro)
                    .accessibilityIdentifier("macro.new")
            }
            TextField("Macro name", text: $draft.name).shortcutField("macro.name")
                .focused($nameFocused).accessibilityFocused($nameAccessible)
            Text("Macro commands").font(.headline)
            TextEditor(text: $draft.script).font(.body.monospaced())
                .accessibilityLabel("Macro commands").shortcutField("macro.commands")
                .frame(height: 138).border(.separator)
            Text("Enter one command per line. For example, use Selection followed by Gain -5 to lower the selected audio by 5 dB.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
            HStack {
                Button("Delete Macro", role: .destructive) {
                    update { library.filter { $0.id != draft.id } }
                }
                .accessibilityIdentifier("macro.delete").disabled(!library.contains(where: { $0.id == draft.id }))
                Spacer()
                Button("Rehearse…") {
                    guard let workspace, let snapshot = draft.snapshot(in: workspace) else { return }
                    rehearsal = MacroRehearsal(macro: draft, snapshot: snapshot)
                }.disabled(workspace.map { !draft.canStart(in: $0) } ?? true)
                    .accessibilityIdentifier("macro.rehearse")
                Button("Close", action: close).keyboardShortcut(.cancelAction).accessibilityIdentifier("macro.close")
                Button("Save Macro") { update { try draft.saved(in: library) } }
                    .accessibilityIdentifier("macro.save")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20).frame(width: 526)
        .shortcutScope(Self.title)
        .onAppear { focusName() }
        .sheet(item: $rehearsal) { preview in MacroReviewView(preview: preview) }
    }

    private func beginMacro() {
        draft = EditMacro(name: "", script: "Selection\n")
        status = ""
        focusName()
    }

    private func focusName() {
        nameFocused = true
        nameAccessible = true
    }

    private func update(_ change: () throws -> [EditMacro]) {
        do {
            let updated = try change()
            try save(updated)
            let previousIndex = library.firstIndex { $0.id == draft.id }
            library = updated
            if let saved = updated.first(where: { $0.id == draft.id }) {
                draft = saved
                status = "Saved " + saved.name + "."
            } else {
                // Continue with the next macro, or the previous one when
                // deleting the final row. Keep the name field reachable.
                let index = min(previousIndex ?? 0, max(0, updated.count - 1))
                draft = updated.isEmpty ? EditMacro(name: "", script: "Selection\n") : updated[index]
                status = "Deleted macro."
                focusName()
            }
        } catch { status = error.localizedDescription }
    }
}
