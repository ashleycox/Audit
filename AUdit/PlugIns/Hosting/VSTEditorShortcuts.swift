import Foundation

/// The helper owns the VST3 edit controller and AppKit event loop, including
/// during monitoring. Sidecars keep shortcut traffic off its audio connection.
enum VSTEditorShortcuts {
    struct Control: Codable, Hashable, Sendable {
        let name: String
        let actions: [String]
    }

    struct Binding: Codable, Equatable, Sendable {
        let name: String
        let action: String
        let key: String
        let keyCode: UInt16?
        let modifiers: UInt8
        let availableDuringTextEntry: Bool
        let isUnmodifiedSymbol: Bool
    }

    @MainActor static func bindings(for controls: [Control], classID: String, store: ShortcutStore = .shared) -> [Binding] {
        var targets = Set<ShortcutTarget>(), result: [Binding] = []
        for control in controls {
            for verb in control.actions {
                let target = ShortcutTarget(kind: "control", context: "VST3 " + classID, name: control.name, action: verb)
                targets.insert(target)
                let shortcuts: [ShortcutChord]
                let fallback: EditorCommand? = switch control.name {
                case "Close Editor": .closeDocument
                case "Return to Document": .returnToDocument
                case "Bring Related Windows Forward": .bringRelatedWindows
                case "Arrange Related Windows on This Screen": .arrangeRelatedWindows
                case "Read Plug-in Display": .readPluginDisplay
                default: nil
                }
                if let fallback, verb == "Choose", store.shortcuts(for: target).isEmpty {
                    shortcuts = store.availableShortcuts(for: fallback)
                } else { shortcuts = store.availableShortcuts(for: target) }
                for chord in shortcuts {
                    result.append(.init(name: control.name, action: verb, key: chord.key,
                                        keyCode: ShortcutChord.specialKeys.first { $0.name == chord.key }?.code,
                                        modifiers: chord.modifiers.rawValue,
                                        availableDuringTextEntry: chord.availableDuringTextEntry,
                                        isUnmodifiedSymbol: chord.isUnmodifiedSymbol))
                }
            }
        }
        InterfaceShortcuts.shared.register(targets)
        return result
    }

    @concurrent static func observe(state: URL, classID: String, window: HostedEditorWindow?) async {
        // The helper publishes the controls its editor exposes, and the app writes its chosen
        // bindings to a separate file. Audio data stays on the worker connection.
        let inventory = state.appendingPathExtension("controls"), assignments = state.appendingPathExtension("shortcuts")
        var files = HostedEditorFiles(state: state)
        defer {
            files.remove()
            try? FileManager.default.removeItem(at: assignments)
            try? FileManager.default.removeItem(at: inventory)
        }
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        var previous: [Binding]?
        while !Task.isCancelled {
            if let window { await files.update(window) }
            if let size = try? inventory.resourceValues(forKeys: [.fileSizeKey]).fileSize, (0...8_388_608).contains(size),
               let data = try? Data(contentsOf: inventory), let controls = try? decoder.decode([Control].self, from: data) {
                let current = await bindings(for: controls, classID: classID)
                if current != previous, let data = try? encoder.encode(current) {
                    do { try data.write(to: assignments, options: .atomic); previous = current } catch { previous = nil }
                }
            } else { previous = nil }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { break }
        }
        await window?.detach()
    }
}
