import AppKit
import AVFAudio
import AudioToolbox
import Testing
@testable import AUdit

@MainActor struct VSTEditorShortcutTests {
    @Test func readingTheVendorDisplayInheritsTheSameAssignmentAsTheAudioUnitEditor() throws {
        let domain = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        // Choose an unused chord that macOS and the app accept. The test concerns assignment inheritance in
        // the worker, so it should not depend on a specific key being available.
        let key = try #require("abcdefghijklmnopqrstuvwxyz".compactMap { letter -> ShortcutChord? in
            let chord = ShortcutChord(String(letter), [.command, .option, .shift])
            return !ShortcutStore.isReserved(chord) && store.targets(for: chord).isEmpty ? chord : nil
        }.first)
        try store.assign(key, to: ShortcutTarget(.readPluginDisplay))
        let binding = VSTEditorShortcuts.bindings(for: [.init(name: "Read Plug-in Display", actions: ["Choose"])],
                                                   classID: "test-reading", store: store)
        #expect(binding.count == 1 && binding.first?.key == key.key)
    }

    @Test func scopedWorkerChordsFollowCurrentPresetAndProtectedKeys() throws {
        let suite = "AUdit.tests.vst.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let key = try #require("123456789abcdefghijklmnopqrstuvwxyz".compactMap { letter -> ShortcutChord? in
            let chord = ShortcutChord(String(letter), [.command, .option, .shift])
            return !ShortcutStore.isReserved(chord) && store.targets(for: chord).isEmpty ? chord : nil
        }.first)
        let target = ShortcutTarget(kind: "control", context: "VST3 fixture", name: "Gain [7]", action: "Increase")
        try store.assign(key, to: target)
        let controls = [VSTEditorShortcuts.Control(name: "Gain [7]", actions: ["Focus", "Increase", "Decrease"]),
                        .init(name: "Close Editor", actions: ["Choose"])]
        let bindings = VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store)
        #expect(bindings.contains { $0.name == "Gain [7]" && $0.action == "Increase" && $0.key == key.key && $0.modifiers == key.modifiers.rawValue })
        #expect(!VSTEditorShortcuts.bindings(for: controls, classID: "other", store: store).contains { $0.name == "Gain [7]" })
        #expect(InterfaceShortcuts.shared.known.contains(target))
        store.remove(key, from: target)
        #expect(!VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store).contains { $0.name == "Gain [7]" })
    }

    @Test func entryAndResetBindingsDoNotReplaceTheSliderBinding() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let controls: [VSTEditorShortcuts.Control] = [
            .init(name: "Gain [7]", actions: ["Increase"]),
            .init(name: "Gain [7] Value", actions: ["Focus"]),
            .init(name: "Reset Gain [7]", actions: ["Activate"])
        ]
        for (control, key) in zip(controls, ["u", "v", "r"]) {
            let target = ShortcutTarget(kind: "control", context: "VST3 fixture", name: control.name, action: control.actions[0])
            try store.assign(.init(key), to: target)
        }
        let bindings = VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store)
        #expect(bindings.map(\.key) == ["u", "v", "r"])
        #expect(bindings.allSatisfy { !$0.availableDuringTextEntry })
    }

    @Test func workerReceivesApprovedVoiceOverChordsAndPreservesTextShortcuts() throws {
        let suite = "AUdit.tests.vst.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let target = ShortcutTarget(kind: "control", context: "VST3 fixture", name: "Gain [7]", action: "Increase")
        let controls = [VSTEditorShortcuts.Control(name: "Gain [7]", actions: ["Increase"])]
        let voiceOver = try #require("qgxyji".map { ShortcutChord(String($0), [.control, .option]) }.first { !ShortcutStore.isReserved($0) })
        #expect(throws: VoiceOverShortcutWarning.self) { try store.assign(voiceOver, to: target) }
        #expect(VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store).isEmpty)
        try store.assign(voiceOver, to: target, voiceOverApproval: .allowOnce)
        try store.assign(ShortcutChord("d"), to: target)
        try store.assign(ShortcutChord("/"), to: target)
        #expect(throws: ShortcutIssue.self) {
            try store.assign(ShortcutChord("q", .command), to: target, voiceOverApproval: .allowOnce)
        }
        let bindings = VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store)
        #expect(bindings.count == 3)
        #expect(bindings.contains { $0.key == voiceOver.key && $0.modifiers == voiceOver.modifiers.rawValue && $0.availableDuringTextEntry })
        #expect(bindings.contains { $0.key == "d" && !$0.availableDuringTextEntry && !$0.isUnmodifiedSymbol })
        #expect(bindings.contains { $0.key == "/" && !$0.availableDuringTextEntry && $0.isUnmodifiedSymbol })
    }

    @Test func popupWindowCommandsInheritTheDocumentBindings() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let command = EditorCommand.returnToDocument
        let controls = [VSTEditorShortcuts.Control(name: command.title, actions: ["Choose"])]
        let bindings = VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store)
        #expect(bindings.count == 1 && bindings.first?.key == "f8")
        #expect(bindings.first?.modifiers == ShortcutChord("f8", .option).modifiers.rawValue)
    }

    @Test func reopeningTheSameInsertCannotReplayAnOldWindowPlacement() throws {
        let registry = RelatedDocumentWindows()
        let owner = SoundDocument()
        let other = SoundDocument()
        defer { owner.close(); other.close() }
        owner.fileURL = URL(fileURLWithPath: "/Sessions/Music/audit-demo.wav")
        other.fileURL = URL(fileURLWithPath: "/Sessions/Interview/audit-demo.wav")
        let link = try #require(HostedEditorWindow(owner))
        let sibling = try #require(HostedEditorWindow(other))
        func report(_ id: UUID = UUID()) -> HostedEditorWindow.Report {
            .init(instance: id, x: 200, y: 100, width: 560, height: 380, requestID: nil, command: nil)
        }
        let first = report()
        let second = report()
        _ = sibling.receive(second, registry: registry)
        let initial = try #require(link.receive(first, registry: registry))
        #expect(initial.document.contains("Music") && !initial.document.contains("/"))
        #expect(registry.hosted(by: owner).count == 1)
        let screen = NSRect(x: -1440, y: 60, width: 1440, height: 840)
        registry.arrange([], hosted: registry.hosted(by: owner), within: screen)
        let positioned = try #require(link.receive(first, registry: registry))
        #expect(positioned.front && positioned.action != nil)
        let frame = NSRect(x: try #require(positioned.x), y: try #require(positioned.y), width: first.width, height: first.height)
        #expect(screen.contains(frame))
        let independent = try #require(sibling.receive(second, registry: registry))
        #expect(independent.action == nil && !independent.front)
        let reopened = try #require(link.receive(report(), registry: registry))
        #expect(reopened.action == nil && reopened.x == nil && !reopened.front && !reopened.close)
        link.detach()
        #expect(registry.hosted(by: owner).isEmpty)
    }

    @Test func hostedWindowReportsRoundTripAndRejectInvalidGeometry() async throws {
        let owner = SoundDocument()
        defer { owner.close() }
        let link = try #require(HostedEditorWindow(owner))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var files = HostedEditorFiles(state: url)
        defer { files.remove() }
        let id = UUID()
        let report = HostedEditorWindow.Report(instance: id, x: 100, y: 125, width: 320, height: 420,
                                               requestID: UUID(), command: EditorCommand.deleteSelection.rawValue)
        try JSONEncoder().encode(report).write(to: files.status)
        await files.update(link)
        let data = try Data(contentsOf: files.response)
        let reply = try JSONDecoder().decode(HostedEditorWindow.Presentation.self, from: data)
        #expect(reply.instance == id && reply.document == owner.displayName)
        #expect(!reply.close && !reply.front)
        let malformed = HostedEditorWindow.Report(instance: id, x: 0, y: 0, width: -1, height: 100,
                                                 requestID: nil, command: nil)
        try JSONEncoder().encode(malformed).write(to: files.status)
        await files.update(link)
        #expect(link.instance == nil && RelatedDocumentWindows.shared.hosted(by: owner).isEmpty)
        link.close()
        #expect(link.receive(report)?.close == true)
    }
}

@MainActor struct AudioUnitWindowOwnershipTests {
    @Test func genericAudioUnitFieldsRespectLimitsAndRestoreTheOpeningValue() async throws {
        let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_HighPassFilter,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        let unit = try await AVAudioUnit.instantiate(with: desc, options: [.loadOutOfProcess])
        let parameter = try #require(unit.auAudioUnit.parameterTree?.allParameters.first { $0.unit == .hertz })
        parameter.value = 400
        let window = PluginWindows.audioUnitWindow(unit.auAudioUnit, custom: nil, title: "High-pass Filter", owner: nil)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 420, height: 260))
        let router = InterfaceShortcuts.shared
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = router.visibleControls(in: window)
        let name = parameter.displayName + " (2)"
        let focus = controls.first { $0.target.controlName == name && $0.target.title.hasSuffix("— Focus") }
        let number = try #require(focus, "\(controls.map(\.target.title))")
        try #require(number.perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("1200", replacementRange: field.selectedRange())
        await Task.yield()
        #expect(parameter.value == 1200)
        field.selectAll(nil)
        field.insertText("oops", replacementRange: field.selectedRange())
        await Task.yield()
        #expect(parameter.value == 1200)
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "audio-unit-bad-value", appearance: .darkAqua)
        let key = "processing.reset.au." + String(parameter.address)
        let reset = try #require(router.visibleControls(in: window).first { $0.target.controlName == key })
        try #require(reset.enabled && reset.perform())
        #expect(parameter.value == 400)
    }

    @Test func parameterWindowsShowTheDocumentWithoutRenamingTheShortcutScope() async throws {
        let owner = SoundDocument()
        owner.fileURL = URL(fileURLWithPath: "/Sessions/Reading/audit-demo.wav")
        defer { owner.close() }
        let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_HighPassFilter,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        let unit = try await AVAudioUnit.instantiate(with: desc, options: [.loadOutOfProcess])
        let window = PluginWindows.audioUnitWindow(unit.auAudioUnit, custom: nil, title: "High-pass Filter", owner: owner)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        #expect(window.title.contains("audit-demo") && !window.title.contains("/"))
        #expect(InterfaceShortcuts().context(for: window) == "High-pass Filter")
        #expect(RelatedDocumentWindows.shared.document(for: window) === owner)
        #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))
        for (width, appearance) in [(420, NSAppearance.Name.aqua), (640, .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(.init(width: width, height: 240))
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            try captureQualityWindow(window, name: "audio-unit-window-\(width)", appearance: appearance, includesTitlebar: true)
        }
        #expect(!window.isVisible)
    }
}
