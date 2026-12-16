import AppKit
import AudioToolbox
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct InitialEditorFocusTests {
    enum SoundLayout { case empty, stereo, transportHidden, bothStripsHidden }

    @Test(arguments: ["editor", "first"], [SoundLayout.empty, .stereo, .transportHidden, .bothStripsHidden])
    func soundFocusStartsOnTheWaveformOrTheFirstEnabledControl(_ choice: String, layout: SoundLayout) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(choice, forKey: "initialEditorFocus")
        // An empty sound offers Record even with both control strips hidden.
        let hideTransport = layout == .transportHidden || layout == .bothStripsHidden
        defaults.set(hideTransport ? "hidden" : "bottom", forKey: "transportLayout")
        defaults.set(layout != .bothStripsHidden, forKey: "showSelectionControls")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let clip: AudioClip = layout == .stereo ? try AudioClip(samples: [[0, 1], [1, 0]], sampleRate: 48_000) : .empty
        let session = EditorSession(clip: clip, displayName: "Focus", speech: speech, defaults: defaults)
        defer { session.close() }
        let controller = DocumentWindow.controller(for: EditorView(session: session).defaultAppStorage(defaults), speech: speech)
        let window = try #require(controller.window as? DocumentWindow)
        defer { window.close() }
        window.applyInitialFocus(in: defaults)

        if choice == "editor" {
            #expect((window.firstResponder as? WaveformInput)?.overview == false)
        } else if layout == .stereo {
            try expectFocus(on: EditorCommand.rewind.title, role: .button, in: window)
        } else {
            try expectFocus(on: EditorCommand.record.title, in: window)
        }
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test(arguments: ["editor", "first"])
    func emptyProjectFocusUsesImportOrTheFirstControl(_ choice: String) async throws {
        try await withProject(tracks: [], choice: choice) { _, window, defaults in
            window.applyInitialFocus(in: defaults)
            let editor = EmptyEditorActions.identifier(for: .importCreate)
            try expectFocus(on: editor, role: .button, in: window)
            #expect(window.focusAudioEditor())
            try expectFocus(on: editor, role: .button, in: window)
        }
    }

    @Test(arguments: ["editor", "first"])
    func projectFocusUsesTheSelectedLaneOrTrackHeaderControls(_ choice: String) async throws {
        let tracks = [TimelineTrack(name: "First"), TimelineTrack(name: "Second")]
        try await withProject(tracks: tracks, choice: choice) { session, window, defaults in
            session.requestTrackFocus(tracks[1].id)
            window.applyInitialFocus(in: defaults)
            await Task { @MainActor in }.value
            if choice == "editor" {
                #expect((window.firstResponder as? LaneResponder)?.track.id == tracks[1].id)
            } else {
                try expectFocus(on: EditorCommand.toggleTimelineTrackHeaders.rawValue, role: .button, in: window)
            }

            // Returning to the window must leave subsequent keyboard navigation intact.
            session.requestTrackFocus(tracks[0].id)
            let deadline = ContinuousClock.now + .seconds(3)
            while (window.firstResponder as? LaneResponder)?.track.id != tracks[0].id && ContinuousClock.now < deadline {
                window.contentView?.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            window.applyInitialFocus(in: defaults)
            #expect((window.firstResponder as? LaneResponder)?.track.id == tracks[0].id)
        }
    }

    private func withProject(
        tracks: [TimelineTrack], choice: String,
        check: @MainActor (TimelineSession, DocumentWindow, UserDefaults) async throws -> Void
    ) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(choice, forKey: "initialEditorFocus")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults)
        session.load(TimelineProject(tracks: tracks))
        let document = TimelineDocument()
        document.fileType = SoundDocument.projectType
        document.attach(session)
        let controller = DocumentWindow.controller(for: TimelineView(session: session).defaultAppStorage(defaults), speech: speech, waveform: false)
        document.addWindowController(controller)
        defer { document.close() }
        let window = try #require(controller.window as? DocumentWindow)
        try await check(session, window, defaults)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    private func expectFocus(on label: String, role: NSAccessibility.Role? = nil, in window: NSWindow) throws {
        let view = try #require(window.firstResponder as? NSView)
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        let point = NSPoint(x: frame.midX, y: frame.midY)
        // Offscreen hit testing can stop at the ruler group. Verify the
        // named child actually covers the native first responder's centre.
        func match(_ item: AnyObject) -> AnyObject? {
            if let role, AUditControlString(item, "AXRole") == role.rawValue,
               AUditControlString(item, "AXIdentifier") == label,
               AUditControlFrame(item).contains(point) { return item }
            for element in AUditControlChildren(item) {
                if let found = match(element as AnyObject) { return found }
            }
            return nil
        }
        let element = try #require(match(window) ?? window.accessibilityHitTest(point))
        if let role { #expect(AUditControlString(element, "AXRole") == role.rawValue) }
        let names = ["AXTitle", "AXDescription", "AXIdentifier"].map { AUditControlString(element, $0) }
        #expect(names.contains(label), "Expected \(label), found \(names)")
    }
}

extension InitialEditorFocusTests {
    @Test func removingTheLastLaneReturnsToImport() async throws {
        let track = TimelineTrack(name: "Speech")
        try await withProject(tracks: [track], choice: "editor") { session, window, defaults in
            window.applyInitialFocus(in: defaults)
            let content = try #require(window.contentView)
            let start = ContinuousClock.now + .seconds(2)
            while !(window.firstResponder is LaneResponder), ContinuousClock.now < start {
                content.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            try #require(window.firstResponder is LaneResponder)
            session.removeTracks([track.id])
            let finish = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < finish {
                content.layoutSubtreeIfNeeded()
                await Task.yield()
                if let view = window.firstResponder as? NSView, !(view is LaneResponder), view.window === window { break }
            }
            try expectFocus(on: EmptyEditorActions.identifier(for: .importCreate), role: .button, in: window)
        }
    }

    /// An intentionally unknown component and a missing asset exercise the
    /// two recovery choices without opening a plug-in or an external file.
    @Test func projectRecoveryKeepsTheLocateControlAvailable() async throws {
        let asset = UUID()
        let track = TimelineTrack(name: "Speech", regions: [
            .init(asset: asset, name: "Interview", start: 0, source: 0..<480_000)
        ])
        let effect = PluginDescriptor(name: "Studio Delay", manufacturer: "Example", type: kAudioUnitType_Effect,
                                      subtype: 0x41443031, vendor: 0x41443032)
        var project = TimelineProject(tracks: [track])
        project.missingMedia[asset] = TimelineMediaRequirement(frames: 480_000, channels: 2)
        project.masterInserts = [PluginInsert(descriptor: effect)]
        try await withProject(tracks: [track], choice: "editor") { session, window, _ in
            session.load(project)
            _ = try await session.pluginCheck?.value
            #expect(session.unavailablePlugins == [effect])
            #expect(!session.editingAvailable)
            let content = try #require(window.contentView)
            for (width, height, appearance) in [(420, 320, NSAppearance.Name.darkAqua), (900, 560, .aqua),
                                                (1440, 900, .accessibilityHighContrastDarkAqua)] {
                window.setContentSize(.init(width: width, height: height))
                content.layoutSubtreeIfNeeded()
                try captureQualityWindow(window, name: "project-recovery-\(width)", appearance: appearance)
                let controls = InterfaceShortcuts().controls(in: window)
                let target = ShortcutTarget(kind: "control", context: "Multitrack", name: "mediaReview.show", action: "Activate")
                #expect(MediaReviewView.targets.contains(target))
                let locate = try #require(controls.first { $0.target == target })
                #expect(locate.enabled)
            }
        }
    }

    @Test func emptyProjectActionsCreateOneTrackAndHandFocusToItsLane() async throws {
        try await withProject(tracks: [], choice: "editor") { session, window, _ in
            let content = try #require(window.contentView)
            for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (900, 560, .darkAqua),
                                                (1200, 720, .accessibilityHighContrastAqua)] {
                window.setContentSize(.init(width: width, height: height))
                content.layoutSubtreeIfNeeded()
                try captureQualityWindow(window, name: "empty-project-" + String(width), appearance: appearance)
            }
            @MainActor func actions() -> [InterfaceShortcuts.Action] { InterfaceShortcuts().controls(in: window) }
            let target = ShortcutTarget(kind: "control", context: "Multitrack", name: "emptyEditor.addMonoTrack", action: "Activate")
            let add = try #require(actions().first { $0.target == target })
            try #require(add.perform())
            let limit = ContinuousClock.now + .seconds(3)
            while !(window.firstResponder is LaneResponder) && ContinuousClock.now < limit {
                content.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            #expect(session.project.tracks.count == 1 && session.project.tracks.first?.format == .mono)
            #expect((window.firstResponder as? LaneResponder)?.track.id == session.project.tracks.first?.id)
            #expect(!actions().contains { $0.target == target })
        }
    }

    @Test func emptySoundOffersTheAvailableCommandKeysAndDisappearsWhenAudioArrives() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: .empty, displayName: "audit-demo.wav", speech: speech, defaults: defaults)
        defer { session.close() }
        let view = EditorView(session: session).defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))
        let controller = DocumentWindow.controller(for: view, speech: speech)
        let document = SoundDocument()
        document.waveform = session
        document.addWindowController(controller)
        defer { document.close() }
        let window = try #require(controller.window as? DocumentWindow)
        window.identifier = .init("AUdit.Surface.Waveform")
        defer { window.close() }
        let content = try #require(window.contentView)
        for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (900, 560, .darkAqua),
                                            (1200, 720, .accessibilityHighContrastAqua)] {
            window.setContentSize(.init(width: width, height: height))
            content.layoutSubtreeIfNeeded()
            try captureQualityWindow(window, name: "empty-sound-" + String(width), appearance: appearance)
        }
        let record = ShortcutTarget(kind: "control", context: "Waveform", name: "emptyEditor.record", action: "Activate")
        #expect(InterfaceShortcuts().controls(in: window).contains { $0.target == record && $0.enabled })
        session.change(to: try .silence(frames: 800, sampleRate: 8_000, channels: 1), playhead: 0, selected: 0..<0, name: "Silence")
        content.layoutSubtreeIfNeeded()
        #expect(!InterfaceShortcuts().controls(in: window).contains { $0.target == record })
    }
}

/// Never present the modeless launch window on the desktop. Exercise the
/// same delegate path, controls and document factory with isolated defaults.
@MainActor struct DocumentLaunchTests {
    private func withLauncher(_ check: (UserDefaults, ShortcutStore, AudioDocumentController) throws -> Void) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // NSDocumentController returns the shared instance even for a
        // new initializer. Keep its original membership and delegate.
        let documents = try #require(NSDocumentController.shared as? AudioDocumentController)
        let previous = documents.documents
        let launch = documents.launch
        defer {
            documents.launch?.dismissChooser()
            documents.launch = launch
            for document in documents.documents where !previous.contains(document) { document.close() }
        }
        try check(defaults, ShortcutStore(defaults: defaults), documents)
    }

    @Test func newInstallationsAskAndSavedLaunchChoicesRemainGlobal() throws {
        try withLauncher { defaults, store, _ in
            let catalogue = SettingEntry.catalogue(in: defaults)
            let entry = try #require(catalogue.first { $0.key == DocumentLaunchAction.key })
            #expect(entry.pane == .general && entry.matches("startup"))
            #expect(entry.factory as? String == "choice")
            #expect(DocumentLaunchAction(in: defaults) == .choice)
            #expect(ProjectPreferenceSchema(catalogue).rules[entry.key] == nil)
            for action in DocumentLaunchAction.allCases {
                defaults.set(action.rawValue, forKey: entry.key)
                #expect(DocumentLaunchAction(in: defaults) == action)
                #expect(entry.changed(in: defaults, shortcuts: store) == (action != .choice))
                #expect(entry.summary(in: defaults, shortcuts: store)?.contains(action.title) == true)
            }
            defaults.set("unrecognised", forKey: entry.key)
            #expect(DocumentLaunchAction(in: defaults) == .choice)
        }
    }

    @Test(arguments: ["sound", "project", "open", "none"])
    func existingPreferencesPerformOnlyTheirOwnAction(_ saved: String) throws {
        try withLauncher { defaults, store, documents in
            defaults.set(saved, forKey: DocumentLaunchAction.key)
            var actions = [EditorCommand]()
            let launch = DocumentLaunch(documents: documents, shortcuts: store, perform: {
                actions.append($0)
                return true
            }, present: { _ in Issue.record("Unexpected chooser") })
            #expect(launch.shouldOpenUntitled == (saved != "none"))
            launch.openUntitled()
            #expect(actions.isEmpty)
            launch.finishLaunching(defaultLaunch: true)
            let expected: [String: [EditorCommand]] = ["sound": [.newSound], "project": [.newProject], "open": [.openDocument], "none": []]
            #expect(actions == expected[saved])
            #expect(launch.chooser == nil)
        }
    }

    @Test func fileOpeningRestorationAndServicesSupersedePendingRequests() throws {
        try withLauncher { _, store, documents in
            let launch = DocumentLaunch(documents: documents, shortcuts: store,
                perform: { _ in Issue.record("Unexpected action"); return false },
                present: { _ in Issue.record("Unexpected chooser") })
            launch.openUntitled()
            launch.finishLaunching(defaultLaunch: false)
            launch.openUntitled()
            #expect(launch.chooser == nil && !launch.shouldOpenUntitled)
            launch.allowReopen()
            #expect(launch.shouldOpenUntitled)
            let document = SoundDocument()
            documents.addDocument(document)
            #expect(!launch.shouldOpenUntitled)
            launch.openUntitled()
            #expect(launch.chooser == nil)
        }
    }

    @Test func anExistingDocumentCancelsAnUntitledRequestEvenIfItClosesBeforeLaunchCompletes() throws {
        try withLauncher { _, store, documents in
            let launch = DocumentLaunch(documents: documents, shortcuts: store,
                perform: { _ in false }, present: { _ in Issue.record("Unexpected chooser") })
            launch.openUntitled()
            let document = TimelineDocument()
            documents.addDocument(document)
            document.close()
            launch.finishLaunching(defaultLaunch: true)
            #expect(launch.chooser == nil)
        }
    }

    @Test(arguments: [EditorCommand.newSound, .newProject])
    func creatingFromTheChooserUsesTheFileMenuFactoryAndClosesTheWindow(_ command: EditorCommand) throws {
        try withLauncher { _, store, documents in
            let launch = DocumentLaunch(documents: documents, shortcuts: store, perform: { action in
                ApplicationActions.openUntitled(action, present: { _ in }, report: { Issue.record($0) }) != nil
            }, present: { _ in })
            launch.finishLaunching(defaultLaunch: true)
            #expect(launch.chooser == nil)
            launch.openUntitled()
            let window = try #require(launch.chooser)
            defer { window.close() }
            launch.openUntitled()
            #expect(launch.chooser === window)
            window.contentView?.layoutSubtreeIfNeeded()
            let action = try #require(InterfaceShortcuts().controls(in: window).first {
                $0.target == target(command == .newSound ? "sound" : "project")
            })
            try #require(action.enabled && action.perform())
            #expect(launch.chooser == nil)
            try #require(documents.documents.count == 1)
            let document = try #require(documents.documents.first)
            #expect(document.fileURL == nil && !document.isDocumentEdited)
            if command == .newSound {
                #expect(document is SoundDocument && document.fileType == "com.microsoft.waveform-audio")
            } else {
                #expect(document is TimelineDocument && document.fileType == SoundDocument.projectType)
            }
        }
    }

    private func target(_ name: String) -> ShortcutTarget {
        ShortcutTarget(kind: "control", context: "New Document", name: "newDocument." + name, action: "Activate")
    }

    @Test func cancelAndOpenAreBindableAndFailedOpensLeaveBothCreationChoices() throws {
        try withLauncher { _, store, documents in
            var actions = [EditorCommand]()
            let launch = DocumentLaunch(documents: documents, shortcuts: store, perform: { actions.append($0); return false }, present: { _ in })
            launch.finishLaunching(defaultLaunch: true)
            launch.openUntitled()
            let window = try #require(launch.chooser)
            defer { window.close() }
            let router = InterfaceShortcuts()
            let chord = ShortcutChord("f16", [.option, .command])
            try store.assign(chord, to: target("open"))
            try #require(router.handle(try event(chord, keyCode: 106, in: window), store: store, keyWindow: window))
            #expect(actions == [.openDocument] && launch.chooser === window)
            let controls = router.controls(in: window)
            #expect(NewDocumentView.targets.isSubset(of: Set(controls.filter(\.enabled).map(\.target))))
            let cancel = try #require(controls.first { $0.target == target("cancel") })
            try #require(cancel.perform())
            #expect(launch.chooser == nil && documents.documents.isEmpty)
        }
    }

    private func event(_ chord: ShortcutChord, keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
            charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: keyCode))
    }

    @Test func chooserDeliversTheFactoryMenuShortcutsWithNoDocument() throws {
        try withLauncher { _, store, _ in
            let window = NewDocumentView.window(shortcuts: store, perform: { _ in false }, cancel: {})
            defer { window.close() }
            let router = InterfaceShortcuts()
            for (chord, keyCode, expected) in [(ShortcutChord("n", .command), UInt16(45), EditorCommand.newSound),
                                              (ShortcutChord("n", [.command, .shift]), 45, .newProject),
                                              (ShortcutChord("o", .command), 31, .openDocument)] {
                var delivered: EditorCommand?
                let key = try event(chord, keyCode: keyCode, in: window)
                #expect(router.handle(key, store: store, keyWindow: window) { delivered = $0; return true })
                #expect(delivered == expected)
            }
        }
    }

    @Test func chooserShowsTheActualSoundFormatAndTemplateOrAnEmptyProject() throws {
        try withLauncher { defaults, store, _ in
            let window = NewDocumentView.window(shortcuts: store, perform: { _ in false }, cancel: {})
            defer { window.close() }
            #expect(!window.isVisible && !window.isRestorable)
            window.contentView?.layoutSubtreeIfNeeded()
            let initial = try #require(window.contentView?.bounds.size)
            #expect(initial.width >= window.contentMinSize.width && initial.height >= window.contentMinSize.height)
            try captureQualityWindow(window, name: "new-document", appearance: .aqua)
            try captureQualityWindow(window, name: "new-document-dark", appearance: .darkAqua, includesTitlebar: true)
            defaults.set(2, forKey: "newSoundChannels")
            defaults.set(96_000, forKey: "newSoundRate")
            let project = TimelineProject(sampleRate: 88_200, tracks: [TimelineTrack(name: "Music")])
            let template = ProjectTemplate(name: "Radio programme with presenter, guests, music and effects", project: project)
            defaults.set(try JSONEncoder().encode([template]), forKey: "projectTemplates")
            defaults.set(template.name, forKey: "newProjectTemplate")
            let formats = NewDocumentView.Formats(in: defaults)
            #expect(formats.sound.contains("Stereo") && formats.sound.contains(96_000.formatted()))
            #expect(formats.project.contains(template.name) && formats.project.contains(88_200.formatted()))
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
            window.setContentSize(window.contentMinSize)
            try captureQualityWindow(window, name: "new-document-small", appearance: .aqua, includesTitlebar: true)
            try captureQualityWindow(window, name: "new-document-small-dark", appearance: .accessibilityHighContrastDarkAqua, includesTitlebar: true)
            window.setContentSize(window.contentMaxSize)
            try captureQualityWindow(window, name: "new-document-large", appearance: .accessibilityHighContrastAqua, includesTitlebar: true)
            try captureQualityWindow(window, name: "new-document-large-dark", appearance: .darkAqua, includesTitlebar: true)
            defaults.set(Data([0]), forKey: "projectTemplates")
            let fallback = NewDocumentView.Formats(in: defaults)
            #expect(fallback.project.contains(DocumentDefaults.newProject(in: defaults).sampleRate.formatted()))
            #expect(!fallback.project.contains(template.name))
        }
    }

    @Test func chooserHandlesEscapeWithoutASelectedDocument() throws {
        try withLauncher { _, store, _ in
            var cancelled = false
            let window = NewDocumentView.window(shortcuts: store, perform: { _ in false }, cancel: { cancelled = true })
            defer { window.close() }
            window.contentView?.layoutSubtreeIfNeeded()
            let escape = try event(.init("escape"), keyCode: 53, in: window)
            #expect(window.performKeyEquivalent(with: escape))
            #expect(cancelled)
        }
    }

    @Test(arguments: [EditorCommand.addMonoTrack, .addStereoTrack])
    func startingWithATrackUsesTheProjectTemplateAndSelectsTheAddedTrack(_ command: EditorCommand) throws {
        try withLauncher { defaults, _, _ in
            defaults.set(44_100, forKey: "newSoundRate")
            let setup = TimelineProject(sampleRate: 96_000, tracks: [TimelineTrack(name: "Music")])
            let template = ProjectTemplate(name: "Radio", project: setup)
            defaults.set(try JSONEncoder().encode([template]), forKey: "projectTemplates")
            defaults.set(template.name, forKey: "newProjectTemplate")
            let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
            let result = ApplicationActions.openUntitled(command, present: { document in
                let timeline = TimelineSession(speech: speech, defaults: defaults)
                timeline.load(DocumentDefaults.newProject(in: defaults))
                (document as? TimelineDocument)?.attach(timeline)
            }, report: { Issue.record($0) })
            let timeline = try #require((result as? TimelineDocument)?.session)
            #expect(timeline.project.sampleRate == 96_000)
            #expect(timeline.project.tracks.count == 2 && timeline.project.tracks.first?.name == "Music")
            let added = try #require(timeline.project.tracks.last)
            #expect(added.format == (command == .addMonoTrack ? .mono : .stereo))
            #expect(timeline.selectedTracks == [added.id])
        }
    }

    @Test func creationFailureReportsTheErrorWithoutReturningThePreviousSound() throws {
        try withLauncher { _, _, documents in
            let previous = SoundDocument()
            documents.addDocument(previous)
            var reported: Error?
            let sound = ApplicationActions.openUntitled(.newSound,
                create: { _ in throw CocoaError(.fileWriteUnknown) },
                present: { _ in Issue.record("Unexpected window") }, report: { reported = $0 })
            #expect(sound == nil && reported != nil)
            #expect(documents.documents.count == 1 && documents.documents.first === previous)
        }
    }

    @Test func theTwoEditorsHaveEqualButtonsAndExposeTheirActualFormats() throws {
        try withLauncher { defaults, store, _ in
            defaults.set(6, forKey: "newSoundChannels")
            defaults.set(192_000, forKey: "newProjectRate")
            let window = NewDocumentView.window(shortcuts: store, perform: { _ in false }, cancel: {})
            defer { window.close() }
            let view = try #require(window.contentView)
            window.setContentSize(window.contentMinSize)
            view.layoutSubtreeIfNeeded()
            func button(_ name: String, value expected: String) throws -> NSRect {
                func find(_ element: AnyObject) -> AnyObject? {
                    if AUditControlString(element, "AXIdentifier") == "newDocument." + name { return element }
                    return AUditControlChildren(element).lazy.compactMap { find($0 as AnyObject) }.first
                }
                let element = try #require(find(view) as? NSObject)
                #expect(AUditControlString(element, "AXRole") == "AXButton")
                let getter = #selector(NSAccessibilityProtocol.accessibilityValue)
                let value = element.responds(to: getter) ? element.perform(getter)?.takeUnretainedValue() as? String : nil
                #expect((value ?? AUditControlString(element, "AXValue")) == expected)
                return AUditControlFrame(element)
            }
            let formats = NewDocumentView.Formats(in: defaults)
            let sound = try button("sound", value: formats.sound)
            let project = try button("project", value: formats.project)
            #expect(!sound.isEmpty && sound.size == project.size && sound.minX == project.minX)
            #expect(!sound.intersects(project))
        }
    }

    @Test func bothDocumentTypesCanBeFoundByTheirEditorName() {
        #expect(CommandSearch("new waveform").includes(.newSound, title: "New Sound", menu: "File"))
        #expect(CommandSearch("new multitrack timeline").includes(.newProject, title: "New Project", menu: "File"))
        #expect(CommandSearch("open project").includes(.openDocument, title: "Open…", menu: "File"))
    }
}
