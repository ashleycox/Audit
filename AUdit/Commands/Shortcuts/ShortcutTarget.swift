import AppKit
import CryptoKit

/// Identifiers travel with a preset. A control is resolved again in the active window on every invocation.
struct ShortcutTarget: Identifiable, Hashable, Sendable {
    let id: String
    let title: String

    init(_ command: EditorCommand) {
        id = command.rawValue
        title = command.title
    }

    init?(id: String) {
        if let command = EditorCommand(rawValue: id) {
            self.id = command.rawValue
            title = command.title
            return
        }
        guard id.utf8.count <= 4096 else { return nil }
        let parts = id.components(separatedBy: "/")
        guard parts.count == 4, ["control", "menu"].contains(parts[0]) || Self.isContextMenuKind(parts[0]),
              let context = Self.decode(parts[1]), !context.isEmpty,
              let name = Self.decode(parts[2]), !name.isEmpty,
              let verb = Self.decode(parts[3]), !verb.isEmpty else { return nil }
        self.id = id
        title = Self.title(context: context, label: name, action: verb)
    }

    // A target rediscovered in another window can carry updated text. Preset equality and
    // hashing depend only on the identifier.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(kind: String, context: String, name: String, action: String, label: String? = nil, contextLabel: String? = nil) {
        id = ([kind] + [context, name, action].map { Self.encode(Self.component($0)) }).joined(separator: "/")
        title = Self.title(context: contextLabel ?? context, label: label ?? name, action: action)
    }

    private static func title(context: String, label: String, action: String) -> String {
        let displayedContext: String
        let displayedLabel: String
        switch context {
        case "Recording Warnings":
            displayedContext = "Recording Problems"
            displayedLabel = label
        case "Review Edit Target":
            displayedContext = "Selection Details"
            displayedLabel = label
        case "Project Inspector":
            displayedContext = "Inspector"
            displayedLabel = label
        case "Review Settings":
            // The title changed, but the stored window context is stable.
            displayedContext = "Compare Settings"
            displayedLabel = label
        case "Add or Move Cue":
            displayedContext = "Add or Move Marker"
            displayedLabel = label == "Cue name" ? "Marker name" : label
        case "Add Cues at Audio Onsets in Selection":
            displayedContext = "Add Markers at Audio Onsets in Selection"
            switch label {
            case "Add Cues": displayedLabel = "Add Markers"
            case "Minimum silence between cues (seconds)": displayedLabel = "Minimum silence between markers (seconds)"
            default: displayedLabel = label
            }
        default:
            displayedContext = context.replacingOccurrences(of: "Effects & Plug-ins › ", with: "Effects › ")
            displayedLabel = label
        }
        return "\(displayedContext) › \(displayedLabel) — \(action)"
    }

    static let stableMenuChoiceMarker = "AUdit.MenuChoice."
    static let presetChoiceMarker = "AUdit.PresetChoice."

    static func presetChoice(_ name: String, in scope: String) -> Self {
        let path = scope == PresetNameMigration.shortcuts ? ["Keyboard Shortcuts", "Preset"]
            : ["Effects & Plug-ins", scope, "Start effect with"]
        return Self(kind: contextMenuKind(rootPath: path), context: path.joined(separator: " › "), name: name, action: "Choose")
    }

    var presetChoiceIdentifier: String { Self.presetChoiceMarker + id }

    /// Version 1 used the visible title for attached and contextual preset menu choices.
    static func migratingPresetItems(_ id: String, migration: PresetNameMigration) -> [String] {
        let parts = id.components(separatedBy: "/")
        guard parts.count == 4, let context = decode(parts[1]), let name = decode(parts[2]),
              decode(parts[3]) == "Choose" else { return [id] }
        var path = name.components(separatedBy: " › ")
        let parents = context.components(separatedBy: " › ") + path.dropLast()
        guard let scope = parents.first, let item = path.last else { return [id] }
        if ["AUdit Settings", "Keyboard Shortcuts"].contains(scope), parts[0] != "control",
           !parents.contains(where: { $0.hasPrefix("effect.start.") }) {
            let choices = migration.settingsChoices(named: item, keyboardOnly: scope == "Keyboard Shortcuts")
            if !choices.isEmpty { return choices.map(\.id) }
        }
        let updated: String
        if let effect = parents.first(where: { $0.hasPrefix("effect.start.") }) {
            updated = migration.resolved(item, in: String(effect.dropFirst("effect.start.".count)))
        } else if ["Keyboard Shortcuts", "AUdit Settings"].contains(scope) {
            if item.hasPrefix("Restore "), item.hasSuffix(" Preset") {
                let old = String(item.dropFirst("Restore ".count).dropLast(" Preset".count))
                updated = "Restore " + PresetNameMigration.name(old) + " Preset"
            } else if scope == "Keyboard Shortcuts" || parents.contains("Preset") || parents.contains("PopUpButton") ||
                        parents == ["AUdit Settings", "Context Menu"] {
                updated = migration.resolved(item, in: PresetNameMigration.shortcuts)
            } else {
                updated = PresetNameMigration.name(item)
            }
        } else if let effect = EffectDefinition(title: scope) {
            if item == "Default" {
                updated = "Reset Parameters"
            } else if effect.title == CatalogEffect.equalizer.rawValue && PresetNameMigration.name(item) == "Default seven bands" {
                updated = "Seven bands"
            } else {
                updated = migration.resolved(item, in: effect.title)
            }
        } else if scope == "Waveform" {
            let effectTitle = parents.dropFirst().compactMap { component -> String? in
                let title = (EditorCommand(rawValue: component)?.title ?? component).trimmingCharacters(in: CharacterSet(charactersIn: "…"))
                return EffectDefinition(title: title)?.title
            }.first
            updated = effectTitle.map { migration.resolved(item, in: $0) } ?? item
        } else {
            return [id]
        }
        guard updated != item else { return [id] }
        path[path.index(before: path.endIndex)] = updated
        return [[parts[0], parts[1], encode(path.joined(separator: " › ")), parts[3]].joined(separator: "/")]
    }

    /// Match a control by the portable name saved with its binding. Its
    /// displayed title can contain the current value or a translated label.
    var controlName: String? { controlComponent(2) }
    var controlAction: String? { controlComponent(3) }

    private func controlComponent(_ index: Int) -> String? {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "control" else { return nil }
        return Self.decode(String(parts[index]))
    }

    var context: String? {
        id.hasPrefix("control/") ? String(id.split(separator: "/")[1]) : nil
    }

    /// All submenus opened from one contextual menu share its active key equivalents.
    static func contextMenuKind(rootPath: [String]) -> String {
        let data = Data(rootPath.map(encode).joined(separator: "/").utf8)
        let digest = Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return "contextMenu." + digest
    }

    private static func isContextMenuKind(_ kind: String) -> Bool {
        let prefix = "contextMenu."
        guard kind.hasPrefix(prefix) else { return false }
        let digest = kind.dropFirst(prefix.count).replacingOccurrences(of: "_", with: "/")
        guard let bytes = Data(base64Encoded: digest) else { return false }
        return bytes.count == SHA256.Digest.byteCount && bytes.base64EncodedString() == digest
    }

    private var contextMenuDomain: Substring? {
        id.hasPrefix("contextMenu.") ? id.prefix { $0 != "/" } : nil
    }

    var isMenuAction: Bool { id.hasPrefix("menu/") || contextMenuDomain != nil }

    var acceptsHeldShortcut: Bool {
        id == EditorCommand.playSlowForward.rawValue || id == EditorCommand.playSlowBackward.rawValue
    }

    var previousMenuID: String? {
        guard contextMenuDomain != nil, let slash = id.firstIndex(of: "/") else { return nil }
        return "menu" + id[slash...]
    }

    func applies(toScope scope: String) -> Bool { context == Self.encode(Self.component(scope)) }

    func routesInScope(_ scope: String) -> Bool {
        applies(toScope: scope) || additionalScopes.contains(scope)
    }

    /// These views can be mounted inside a document or its detached
    /// inspector. Their original IDs must still resolve in either location.
    private var additionalScopes: [String] {
        if applies(toScope: EditComparisonView.scope) { return ["Waveform", "Multitrack"] }
        if applies(toScope: "Review Edit Target") { return ["Waveform", "Multitrack", "Project Inspector"] }
        if applies(toScope: "Track Status") { return ["Multitrack", "Project Inspector"] }
        return []
    }

    private static func component(_ value: String) -> String {
        let cleaned = value.components(separatedBy: .controlCharacters).joined(separator: " ")
        guard cleaned.utf8.count > 896 else { return cleaned }
        let digest = Data(SHA256.hash(data: Data(cleaned.utf8))).base64EncodedString()
        return String(decoding: cleaned.utf8.prefix(768), as: UTF8.self) + " " + digest
    }

    // Conflicts depend on whether targets can compete in the same context. Distinct surfaces
    // can reuse a key when only one surface can route it.
    func overlaps(_ other: Self) -> Bool {
        if let domain = contextMenuDomain, let theirs = other.contextMenuDomain { return domain == theirs }
        if let context, let theirs = other.context {
            if context == theirs { return true }
            return additionalScopes.contains(where: other.applies(toScope:))
                || other.additionalScopes.contains(where: applies(toScope:))
        }
        if context != nil, let command = EditorCommand(rawValue: other.id) { return overlaps(command) }
        if other.context != nil, let command = EditorCommand(rawValue: id) { return other.overlaps(command) }
        return true
    }

    private func overlaps(_ command: EditorCommand) -> Bool {
        !command.requiresEditorForShortcut || ["Waveform", "Multitrack", "Control"].contains(where: routesInScope(_:))
    }

    private static func encode(_ string: String) -> String {
        Data(string.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
    }

    private static func decode(_ string: String) -> String? {
        guard let data = Data(base64Encoded: string.replacingOccurrences(of: "_", with: "/")),
              let text = String(data: data, encoding: .utf8), encode(text) == string,
              !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return text
    }
}

extension EditorCommand {
    /// The document window supplies the responder for these actions even
    /// when a toolbar or inspector has focus. A native menu used to route
    /// their bindings directly. Keep the same scope in the key dispatcher.
    var usesDocumentWindow: Bool {
        switch self {
        case .timecodeReference, .readSMPTE, .mixAutomation, .commandMacros, .floatEditorWindow: true
        default: false
        }
    }

    /// Commands with application, utility-window, recording-panel or native text responders overlap controls.
    var requiresEditorForShortcut: Bool {
        if [.stageMarkedCut, .stageMarkedGain, .stageNamedCuts, .stageNamedGain, .chooseStagedRoomTone, .stageFindingCut, .stageFindingRoomTone, .stageFindingRepair, .repairCentre, .reviewStagedEdits, .focusAudioEditor, .focusAnalysisPane, .toggleAnalysisPane, .openAnalysisCaptions, .browseAnalysis, .readPluginDisplay, .spatialAudioMix].contains(self) { return false }
        if soundTool != nil || usesDocumentWindow { return false }
        switch self {
        case .playbackOutput, .newSound, .newProject, .addMonoTrack, .addStereoTrack, .openDocument, .showSettings, .showShortcuts, .shortcutHelp, .shortcutPractice, .assignFocusedShortcut, .runCommand, .openHelp, .donate, .closeDocument,
             .checkForUpdates, .toggleAutomaticUpdates,
             .saveDocument, .saveAs, .customizeToolbar,
             .shareSelection, .shareProjectMix, .shareProjectArchive, .revealDocument,
             .closeAllDocuments, .cascadeDocuments, .tileDocumentsHorizontally, .tileDocumentsVertically,
             .switchControl, .showControl, .nextSoundWindow, .pauseRecording, .stopRecording,
             .quickRecord, .openLatestTake, .showQuickRecording, .manageQuickRecordingPresets,
             .copy, .cut, .paste, .selectAll, .undo, .redo, .browseUndoHistory, .browseClipsAndCues: return false
        default: return true
        }
    }
}
