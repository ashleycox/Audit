import AppKit
import Testing
@testable import AUdit

/// Exercise both sides of the pin control in real, offscreen grouped forms.
/// An override equal to today's application value still needs a visible pin.
@MainActor struct ProjectSettingControlTests {
    private func element(_ id: String, in window: NSWindow) throws -> AnyObject {
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        var match: AnyObject?
        var seen = [ObjectIdentifier: AnyObject]()
        var queue: [AnyObject] = [root]
        while let item = queue.popLast() {
            let key = ObjectIdentifier(item)
            guard seen[key] == nil else { continue }
            seen[key] = item
            if AUditControlString(item, "AXIdentifier") == id {
                match = item
                break
            }
            queue.append(contentsOf: AUditControlChildren(item).map { $0 as AnyObject })
        }
        return try #require(match, "Missing control \(id)")
    }

    @Test func pinAndResetAreBesideTheActualSwitchAtMinimumWidth() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let key = "showOverview"
        app.set(true, forKey: key)
        let project = ProjectPreferences(application: app, suite: suite)
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { controller.close() }
        window.setContentSize(window.contentMinSize)
        controller.navigation.show(.display)
        await controller.navigation.revealTask?.value
        let original = AUditControlFrame(try element(key, in: window))
        let pin = try element("pin." + key, in: window)
        #expect(AUditControlString(pin, "AXRole") == "AXButton")
        #expect(AUditControlString(pin, "AXDescription") == "Keep This Value in Project, Show full-file overview")
        #expect(AUditControlFrame(pin).minX >= original.maxX)
        #expect(abs(AUditControlFrame(pin).midY - original.midY) <= 2)
        #expect(AUditActivateControl(pin, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(project.overrides(key: key))
        app.set(false, forKey: key)
        #expect(project.defaults.bool(forKey: key))
        await Task.yield()
        let reset = try element("inherit." + key, in: window)
        #expect(AUditControlString(reset, "AXDescription") == "Use Application Setting for Show full-file overview")
        #expect(abs(AUditControlFrame(reset).midY - original.midY) <= 2)
        #expect(AUditActivateControl(reset, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        #expect(!project.overrides(key: key))
        #expect(!project.defaults.bool(forKey: key))
        _ = try element("pin." + key, in: window)
        #expect(!window.isVisible)
    }

    @Test func aKeyCanPinAnInheritedValueInAFoldedGroupAndResumeInheritance() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { controller.close() }
        controller.navigation.show(.templates)
        await controller.navigation.revealTask?.value
        let store = ShortcutStore(defaults: app)
        let router = InterfaceShortcuts()
        let key = "newTrack.linked"
        for prefix in ["pin.", "inherit."] {
            window.contentView?.layoutSubtreeIfNeeded()
            let target = ShortcutTarget(kind: "control", context: "Project Settings", name: prefix + key, action: "Activate")
            #expect(SettingsControlShortcuts.targets.contains(target))
            try store.assign(.init("q"), to: target, replacingConflict: true)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                      windowNumber: 0, context: nil, characters: "q",
                                                      charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
            #expect(router.handle(event, store: store, keyWindow: window))
            await ShortcutDisclosure.pending(in: window)?.value
            #expect(project.overrides(key: key) == (prefix == "pin."))
            #expect(!project.defaults.bool(forKey: key))
            #expect(app.object(forKey: key) == nil)
        }
    }

    @Test func formatSpecificResetLeavesOtherEncoderOptionsPinned() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { controller.close() }
        let model = controller.navigation
        let entries = model.encoderEntries(for: .flac)
        let rate = try #require(entries.first { $0.option?.id == "encoder.sampleRate" })
        let channels = try #require(entries.first { $0.option?.id == "encoder.channels" })
        project.pin(rate)
        project.pin(channels)
        model.show(.files, setting: rate)
        await model.revealTask?.value
        let button = try element("inherit." + rate.key, in: window)
        #expect(AUditActivateControl(button, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(!project.overrides(rate))
        #expect(project.overrides(channels))
        await Task.yield()
        _ = try element("pin." + rate.key, in: window)
        model.restoreReset()
        #expect(project.overrides(rate))
    }

    @Test func choosingAFactoryToneValueKeepsTheOtherPinnedFields() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let duration = SignalGeneratorParameter.duration
        let frequency = SignalGeneratorParameter.frequency
        app.set("11", forKey: duration.key(in: .tone))
        let project = ProjectPreferences(application: app, suite: suite)
        project.defaults.set(frequency.factory(), forKey: frequency.key(in: .tone))
        let previous = SignalGeneratorValues(.tone, defaults: project.defaults)
        var values = previous
        values[duration] = values.initial(duration, rate: nil)
        values.save(in: project.defaults, changesFrom: previous)
        #expect(project.defaults.string(forKey: duration.key(in: .tone)) == duration.factory())
        #expect(Set(project.explicitValues.keys) == [duration.key(in: .tone), frequency.key(in: .tone)])
    }

    @Test func changingSpeechRateKeepsTheOtherGeneratorSettingsInherited() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        let previous = SpeechGeneratorOptions.load(defaults: project.defaults)
        var options = previous
        options.rate = 0.7
        options.save(defaults: project.defaults, changesFrom: previous)
        app.set(0.6, forKey: "generator.speech.volume")
        #expect(Set(project.explicitValues.keys) == ["generator.speech.rate"])
        #expect(SpeechGeneratorOptions.load(defaults: project.defaults).volume == 0.6)
    }
}

extension ProjectSettingControlTests {
    @Test func inheritingThePlaybackDevicePreservesTheChosenPair() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        // A disconnected device still has an independent saved channel
        // pair. This exercises the device chooser without opening hardware.
        project.defaults.set("unavailable-test-device", forKey: "playbackDevice")
        project.defaults.set(3, forKey: "playbackPair")
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { controller.close() }
        controller.navigation.show(.devices)
        await controller.navigation.revealTask?.value
        let button = try element("inherit.playbackDevice", in: window)
        #expect(AUditActivateControl(button, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        _ = try element("pin.playbackDevice", in: window)
        #expect(!project.overrides(key: "playbackDevice"))
        #expect(project.defaults.integer(forKey: "playbackPair") == 3)
    }
}
