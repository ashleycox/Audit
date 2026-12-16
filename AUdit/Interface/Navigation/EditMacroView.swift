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
                })) {
                    Text("New macro").tag(UUID?.none)
                    ForEach(library) { entry in Text(entry.name).tag(Optional(entry.id)) }
                }.accessibilityIdentifier("macro.saved")
                Button("New") { draft = EditMacro(name: "", script: "Selection\n"); status = "" }
                    .accessibilityIdentifier("macro.new")
            }
            TextField("Macro name", text: $draft.name).shortcutField("macro.name")
            Text("Macro commands").font(.headline)
            TextEditor(text: $draft.script).font(.body.monospaced())
                .accessibilityLabel("Macro commands").shortcutField("macro.commands")
                .frame(height: 138).border(.separator)
            Text("Enter one command per line. Select audio with Selection, All, Range 100 800, Named Breath, Exclude Breath 2 or Expand 10.")
            Text("Use Gain -5, Normalize -1, Fade In, Fade Out, Mute, Invert, Reverse or Chain followed by its name. Finish with Cut to remove the selected audio.")
            Text("For review, follow selection commands with Stage Cut or Stage Gain -5. Run a saved macro from Edit → Macros or assign it a key.")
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
        .sheet(item: $rehearsal) { preview in MacroReviewView(preview: preview) }
    }

    private func update(_ change: () throws -> [EditMacro]) {
        do {
            let updated = try change()
            try save(updated)
            library = updated
            if let saved = updated.first(where: { $0.id == draft.id }) {
                draft = saved
                status = "Saved " + saved.name + "."
            } else {
                draft = updated.first ?? EditMacro(name: "", script: "Selection\n")
                status = "Deleted macro."
            }
        } catch { status = error.localizedDescription }
    }
}
