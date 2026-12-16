import AppKit

/// Items that belong to the current workspace, rather than the fixed menu
/// command set. Build one index per palette. A saved shortcut must never be
/// retargeted by reordering a list or renaming a marker.
@MainActor struct CommandDestination: Identifiable {
    let id: String
    let title: String
    let location: String
    let hint: String
    let help: [String]
    let shortcut: ShortcutTarget?
    let unavailableReason: () -> String?
    let available: () -> Bool
    let perform: () -> Bool
    let name: String
    let keywords: String
    let context: String
    let preferred: Set<String>

    init(id: String, title: String, location: String, hint: String, help: [String],
         keywords: String = "", preferred: [String] = [], shortcut: ShortcutTarget? = nil,
         unavailableReason: @escaping () -> String? = { nil },
         available: @escaping () -> Bool = { true }, perform: @escaping () -> Bool) {
        self.id = id
        self.title = title
        self.location = location
        self.hint = hint
        self.help = help
        self.shortcut = shortcut
        self.unavailableReason = unavailableReason
        self.available = available
        self.perform = perform
        name = CommandSearch.normalized(title)
        self.keywords = name + " " + CommandSearch.normalized(keywords)
        context = self.keywords + " " + CommandSearch.normalized(location)
        self.preferred = Set(preferred.map(CommandSearch.normalized))
    }
}

/// The row identity is independent of its title. Several markers, presets
/// and even open documents can have the same name.
struct CommandMatch: Identifiable {
    let id: String
    let command: EditorCommand?
    let destination: CommandDestination?
    let title: String
    let path: String
    let hint: String

    init(_ command: EditorCommand, title: String, path: String) {
        self.id = command.rawValue
        self.command = command
        self.destination = nil
        self.title = title
        self.path = path
        self.hint = command.helpTagText
    }

    @MainActor init(_ item: CommandDestination) {
        id = item.id
        command = nil
        destination = item
        title = item.title
        path = item.location
        hint = item.hint
    }

    @MainActor var shortcut: ShortcutTarget? {
        command?.shortcutTarget(in: .shared) ?? destination?.shortcut
    }
}

@MainActor enum CommandDirectory {
    /// Every document action is scoped to the window that opened Run Command.
    /// A different document can become main while the panel is visible.
    static func items(in owner: NSWindow?, menus: ApplicationMenus) -> [CommandDestination] {
        let document = owner?.windowController?.document as? NSDocument
        let timeline = document?.activeTimeline
        let sound = (document as? SoundDocument)?.session
        let defaults = timeline?.defaults ?? sound?.defaults ?? menus.commandDefaults
        let local = timeline?.preferences?.local ?? menus.commandDefaults
        var items = preferences(in: local, project: nil)
        if let timeline, timeline.preferences != nil {
            items += preferences(in: timeline.defaults, project: timeline)
        }
        items += menus.nativeDestinations(in: owner)
        items += documents()
        items += audio(sound: sound, timeline: timeline)
        items += exports(in: owner, defaults: defaults)
        items += effects(in: owner, defaults: defaults, menus: menus)
        items += presets(in: owner, defaults: defaults, menus: menus)
        return items
    }

    static func preferences(in defaults: UserDefaults, project: TimelineSession?) -> [CommandDestination] {
        let scope = project == nil ? "AUdit Settings" : "Project Settings"
        return SettingEntry.catalogue(in: defaults).compactMap { entry in
            if project != nil && (entry.pane == .shortcuts || ProjectPreferenceSchema.shared.contains(entry.key)) { return nil }
            let input = entry.key == "recordingInput"
            let key = entry.key
            let shortcut = ShortcutTarget(kind: "control", context: scope, name: "search." + key,
                                          action: "Activate", label: "Show " + entry.label)
            let shared = project == nil
            return CommandDestination(id: scope + "." + key, title: entry.label, location: scope + " → " + entry.location,
                                      hint: "Open this setting in " + scope + ".", help: entry.helpKeys,
                                      keywords: entry.searchTerms + (input ? " change microphone mic input" : ""),
                                      preferred: input ? ["change microphone", "change mic", "choose microphone"] : [],
                                      shortcut: shortcut) { [weak project] in
                if shared {
                    ApplicationActions.showSettings(entry.pane, setting: key)
                } else {
                    guard let project, project.preferences != nil else { return false }
                    project.showProjectSettings(entry.pane, setting: entry)
                }
                return true
            }
        }
    }

    private static func documents() -> [CommandDestination] {
        NSDocumentController.shared.documents.compactMap { document in
            guard let window = document.windowControllers.first?.window else { return nil }
            let folder = document.fileURL?.deletingLastPathComponent().lastPathComponent
            return CommandDestination(id: "document.\(ObjectIdentifier(document))", title: document.displayName,
                                      location: ["Open Documents", folder].compactMap { $0 }.joined(separator: " → "),
                                      hint: "Switch to this document.", help: ["file-and-window-commands"],
                                      keywords: "switch window sound project", available: { [weak window] in
                window?.windowController?.document != nil
            }) { [weak window, weak document] in
                guard let window, let document, window.windowController?.document as? NSDocument === document else { return false }
                window.makeKeyAndOrderFront(nil)
                return true
            }
        }
    }

    static func audio(sound: EditorSession?, timeline: TimelineSession?) -> [CommandDestination] {
        var result = [CommandDestination]()
        if let timeline {
            for (offset, track) in timeline.project.tracks.enumerated() {
                let id = track.id
                let name = timeline.trackNames[track]
                let position = "Track \(offset + 1)"
                // One number per result, even for the default “Track 2”.
                let location = name == track.name && name.caseInsensitiveCompare(position) != .orderedSame ? position : "Tracks"
                result.append(.init(id: "track." + id.uuidString, title: name, location: location,
                                    hint: "Focus this track and keep the editing selection.", help: ["edit-clips-and-mix-a-project"],
                                    keywords: "focus go to track", available: { [weak timeline] in
                    timeline?.timelineNavigationAvailable == true
                }) { [weak timeline] in
                    guard let timeline, timeline.timelineNavigationAvailable, timeline.project.tracks.contains(where: { $0.id == id }) else { return false }
                    timeline.requestTrackFocus(id, preservingSelectionAnchor: true)
                    return true
                })
            }
        }
        let rate = timeline?.rate ?? sound?.clip.sampleRate ?? 1
        // Search every track, including muted tracks and those outside
        // the editing selection. Transport navigation has a narrower scope.
        let cues = timeline.map { $0.project.cues(in: $0.project.tracks) } ?? sound?.clip.cuePoints ?? []
        let markers = Dictionary(grouping: cues, by: \.frame).mapValues { $0.map(\.name) }
        for (frame, names) in markers {
            let position = EditorTime.string(frame: frame, rate: rate)
            var seen = Set<String>()
            let title = names.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
            result.append(.init(id: "marker.\(frame)", title: title.isEmpty ? "Marker at " + position : title,
                                location: "Markers → " + position, hint: "Move the playhead to this marker.",
                                help: ["markers-and-zoom"], keywords: "cue marker go to jump",
                                available: { [weak timeline, weak sound] in
                timeline?.canSeekTimelineRuler ?? (sound?.canUseMarker(at: frame) == true)
            }) { [weak timeline, weak sound] in
                if let timeline {
                    guard timeline.canSeekTimelineRuler,
                          timeline.project.cues(in: timeline.project.tracks)
                            .filter({ $0.frame == frame }).map(\.name) == names else { return false }
                    timeline.seek(frame)
                } else {
                    guard let sound, sound.canUseMarker(at: frame),
                          sound.clip.cuePoints.filter({ $0.frame == frame }).map(\.name) == names else { return false }
                    sound.goToMarker(at: frame)
                }
                return true
            })
        }
        return result
    }

    private static func exports(in owner: NSWindow?, defaults: UserDefaults) -> [CommandDestination] {
        let formats = AudioEncoding.allCases.map { format in
            let name = format.exportName
            return CommandDestination(id: "export." + format.rawValue, title: "Export as " + name + "…",
                                      location: "File → Export Audio", hint: "Choose a destination and review the encoding before exporting a copy.",
                                      help: ["export-one-or-more-formats"], keywords: "save as copy convert to " + format.fileExtension,
                                      preferred: ["save as " + name, "save as " + format.fileExtension, "convert to " + name],
                                      available: { [weak owner] in MultipleExportWindow.canShow(in: owner, format: format) }) { [weak owner] in
                MultipleExportWindow.show(in: owner, format: format)
            }
        }
        let setups = defaults.data(forKey: ExportSetup.key).flatMap { try? ExportSetup.decode($0) } ?? []
        return formats + setups.map { setup in
            CommandDestination(id: "setup." + setup.id, title: setup.name, location: "File → Export Audio → Advanced Options → Export Setups",
                               hint: "Open this export setup and choose where to save the files.",
                               help: ["export-one-or-more-formats"], keywords: "save export setup preset",
                               available: { [weak owner] in MultipleExportWindow.canShow(in: owner, setup: setup) }) { [weak owner] in
                MultipleExportWindow.show(in: owner, setup: setup)
            }
        }
    }
}
