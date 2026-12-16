import SwiftUI

/// Same order as effect presets. The script, selection and starting
/// defaults stay outside this control even when it loads a saved sound.
struct GeneratorPresetBar: View {
    private let openingPreset: GeneratorPreset?
    @State private var opened = false
    private let library: GeneratorPresetLibrary
    private let current: GeneratorPreset.Values?
    private let apply: (GeneratorPreset.Values?) -> Void
    @State private var name = ""
    @State private var saved: GeneratorPresetLibrary.Snapshot?
    @State private var issue: String?
    @State private var replacing: GeneratorPreset?
    @State private var removing: GeneratorPreset?

    init(signal: Binding<SignalGeneratorValues>, rate: Double, usesSelection: Bool, defaults: UserDefaults, openingPreset: GeneratorPreset? = nil) {
        self.openingPreset = openingPreset
        var values = signal.wrappedValue
        // If the user has just hidden an incomplete duration by switching
        // to selection length, keep a usable fallback for an empty selection.
        if usesSelection, values.issue(sampleRate: rate)?.field == .duration {
            let starting = SignalGeneratorValues(values.kind, defaults: defaults, sampleRate: rate)
            values[.duration] = starting.issue(sampleRate: rate)?.field == .duration
                ? values.initial(.duration, rate: rate) : starting[.duration]
        }
        library = .init(kind: .signal(values.kind), defaults: defaults)
        current = values.validationError(sampleRate: rate) == nil ? .signal(values.presetFields) : nil
        apply = { item in
            if case .signal(let fields) = item {
                if let loaded = SignalGeneratorValues(values.kind, preset: fields, sampleRate: rate) {
                    signal.wrappedValue = loaded
                }
            } else {
                signal.wrappedValue = SignalGeneratorValues(values.kind, defaults: defaults, sampleRate: rate)
            }
        }
    }

    init(speech: Binding<SpeechGeneratorOptions>, drafts: ProcessingDrafts, voiceAvailable: Bool,
         defaults: UserDefaults, openingPreset: GeneratorPreset? = nil, starting: @escaping () -> SpeechGeneratorOptions) {
        self.openingPreset = openingPreset
        library = .init(kind: .speech, defaults: defaults)
        let values = GeneratorPreset.Values.speech(speech.wrappedValue)
        current = voiceAvailable && drafts.valid && values.valid(for: .speech) ? values : nil
        apply = { item in
            drafts.clearAll()
            speech.wrappedValue = item?.speechOptions(in: defaults) ?? starting()
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var previous: GeneratorPreset? { saved?.named(trimmed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                GeneratorPresetMenu(snapshot: saved, project: library.isProject) { item in
                    if let item {
                        recall(item)
                    } else {
                        apply(nil)
                        name = ""
                    }
                }
                .fixedSize()
                TextField("Preset name", text: $name)
                    .accessibilityLabel("Preset name").shortcutField("Preset name")
                    .frame(minWidth: 44)
                Button("Save Preset") {
                    if let previous { replacing = previous }
                    else { save(replacing: nil) }
                }
                .disabled(current == nil || saved == nil || GeneratorPreset.nameProblem(trimmed) != nil)
                .confirmationDialog("Replace the preset “\(replacing?.name ?? "")”?", isPresented: Binding(
                    get: { replacing != nil }, set: { if !$0 { replacing = nil } }
                ), titleVisibility: .visible, presenting: replacing) { item in
                    Button("Replace Preset", role: .destructive) { save(replacing: item) }
                    Button("Cancel", role: .cancel) {}
                }
                Button {
                    removing = previous
                } label: {
                    Image(systemName: "minus.circle").font(.title3)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove Preset").accessibilityIdentifier("Remove Preset")
                .helpTag("Remove Preset").disabled(previous == nil)
                .confirmationDialog("Remove the preset “\(removing?.name ?? "")”?", isPresented: Binding(
                    get: { removing != nil }, set: { if !$0 { removing = nil } }
                ), titleVisibility: .visible, presenting: removing) { item in
                    Button("Remove Preset", role: .destructive) {
                        change {
                            try library.remove(item)
                            name = ""
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
            if let warning = issue ?? (name.isEmpty ? nil : GeneratorPreset.nameProblem(trimmed)) {
                EffectDependencyWarning(text: warning)
            }
        }
        .onAppear {
            refresh()
            guard !opened, let openingPreset else { return }
            opened = true
            recall(openingPreset)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)) { notification in
            guard let store = notification.object as? UserDefaults, store === library.defaults ||
                store === ProjectPreferences.owner(of: library.defaults)?.local else { return }
            refresh()
        }
    }

    private func recall(_ preset: GeneratorPreset) {
        change {
            apply(try library.recall(preset))
            name = preset.name
        }
    }

    private func save(replacing previous: GeneratorPreset?) {
        guard let current else { return }
        change {
            try library.save(.init(name: trimmed, values: current), replacing: previous)
            name = trimmed
        }
    }

    private func refresh() {
        do { saved = try library.snapshot(); issue = nil }
        catch { saved = nil; issue = error.localizedDescription }
    }

    private func change(_ operation: () throws -> Void) {
        do { try operation(); refresh() }
        catch {
            refresh()
            issue = error.localizedDescription
        }
    }
}

/// Keep the menu items available to Keyboard Shortcuts while the menu is
/// closed. The item identifier follows the same preset from the app to a
/// project, even when its displayed scope changes.
private struct GeneratorPresetMenu: NSViewRepresentable {
    let snapshot: GeneratorPresetLibrary.Snapshot?
    let project: Bool
    let choose: (GeneratorPreset?) -> Void
    @Environment(\.isEnabled) private var enabled

    final class Coordinator: NSObject {
        var choose: ((GeneratorPreset?) -> Void)?
        var snapshot: GeneratorPresetLibrary.Snapshot?

        @objc func selected(_ item: NSMenuItem) {
            choose?(item.representedObject as? GeneratorPreset)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier("Presets")
        button.setAccessibilityLabel("Presets")
        button.addItem(withTitle: "Presets")
        let start = button.menu?.addItem(withTitle: "Starting Values", action: #selector(Coordinator.selected(_:)), keyEquivalent: "")
        start?.target = context.coordinator
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.isEnabled = enabled
        let coordinator = context.coordinator
        coordinator.choose = choose
        guard coordinator.snapshot != snapshot, let menu = button.menu else { return }
        coordinator.snapshot = snapshot
        for item in menu.items.dropFirst(2) { menu.removeItem(item) }
        guard let snapshot else { return }
        func append(_ items: [GeneratorPreset], scope: String) {
            guard !items.isEmpty else { return }
            menu.addItem(.separator())
            for sound in items {
                let item = menu.addItem(withTitle: sound.name + scope, action: #selector(Coordinator.selected(_:)), keyEquivalent: "")
                item.target = coordinator
                item.representedObject = sound
                item.setAccessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + sound.id)
            }
        }
        append(snapshot.saved, scope: project ? " (Project)" : "")
        append(snapshot.inherited, scope: " (Application)")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}
