import Foundation
import Testing
@testable import AUdit

struct ChannelEditingTests {
    private let right = 0.1234567890123

    private func stereo(_ left: [Double]) throws -> AudioClip {
        let values = left.flatMap { [$0, right] }
        return try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: left.count, rate: 1000, channels: 2)
    }

    @Test func partialRippleCutRetainsOtherChannelAndPadsTail() async throws {
        let clip = try stereo([1, 2, 3, 4, 5])
        // A ripple cut moves samples only in the selected channel. The constant right channel makes any
        // unintended shift visible and requires zero padding on the left to keep the shared duration.
        let edit = try await ChannelEditing.edit(.cut, document: clip, channels: [0], range: 1..<3, clipboard: nil, ripple: true)
        #expect(edit.output.interleaved(0..<5) == [1, right, 4, right, 5, right, 0, right, 0, right])
        #expect(edit.selected == 1..<1)
        #expect(edit.copied?.channelCount == 1)
        #expect(edit.copied?.interleaved(0..<2) == [2, 3])
    }

    @Test func partialPasteAppendsWithoutMovingOtherChannels() async throws {
        let source = try stereo([1, 2, 3])
        let clipboard = try stereo([7, 8])
        let edit = try await ChannelEditing.edit(.paste, document: source, channels: [0], range: 1..<1, clipboard: clipboard, ripple: true)
        #expect(edit.output.interleaved(0..<5) == [1, right, 7, right, 8, right, 2, 0, 3, 0])
        #expect(edit.selected == 1..<3)
        let mix = try await ChannelEditing.edit(.mixClipboard, document: source, channels: [0], range: 2..<2, clipboard: clipboard, ripple: true)
        #expect(mix.output.interleaved(0..<4) == [1, right, 2, right, 10, right, 8, 0])
    }

    @Test func onlyTargetChannelsAreProcessedAndPreviewed() async throws {
        let source = try stereo([1, 2, 3])
        let edit = try await ChannelEditing.render(source, channels: [0], range: 1..<3) { try AudioEffects.invert($0) }
        #expect(edit.output.interleaved(0..<3) == [1, right, -2, right, -3, right])
        let extracted = try await ChannelEditing.selected(source, channels: [1])
        let preview = try await ChannelEditing.audition(extracted, channels: [1], sourceCount: 2)
        #expect(preview.interleaved(0..<3) == [0, right, 0, right, 0, right])
    }

    @Test func clipboardCrossfadeHonoursDirectionAndChannelScope() async throws {
        let selected = try stereo([1, 2, 3]).selectingChannels([0])
        let incoming = try stereo([10, 20, 30])
        let after = try await ChannelEditing.crossfade(selected, clipboard: incoming, seconds: 0.002, rate: 1000,
                                                       channels: [0], sourceCount: 2, before: false, equalPower: false)
        #expect(after.interleaved(0..<4) == [1, 2, 20, 30])
        let before = try await ChannelEditing.crossfade(selected, clipboard: incoming, seconds: 0.002, rate: 1000,
                                                        channels: [0], sourceCount: 2, before: true, equalPower: false)
        #expect(before.interleaved(0..<4) == [10, 20, 2, 3])
    }

    @Test @MainActor func keyboardChannelSelectionAndNamedCueUndo() throws {
        let session = EditorSession(clip: try stereo([1, 2, 3, 4]), displayName: "Stereo")
        session.perform(.toggleRight)
        #expect(session.selectedChannels == [0])
        #expect(session.channelSummary == "Left channel")
        session.perform(.toggleLeft)
        #expect(session.selectedChannels == [0])
        session.perform(.allChannels)
        #expect(session.selectedChannels == [0, 1])
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        undo.beginUndoGrouping()
        session.editCue(at: 1, to: 1, name: "Verse")
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
        session.editCue(at: 1, to: 3, name: "Bridge")
        undo.endUndoGrouping()
        #expect(session.clip.cuePoints == [.init(frame: 3, name: "Bridge")])
        undo.undo()
        #expect(session.clip.cuePoints == [.init(frame: 1, name: "Verse")])
        session.select(1..<4)
        session.perform(.previousCueRange)
        #expect(session.selection == 0..<1)
    }
    @Test func clipboardNoiseReductionAttenuatesRightHumAndPreservesLeftSamples() async throws {
        let length = 4096, rate = 8192.0
        let signal = (0..<length).flatMap { frame -> [Double] in
            let t = Double(frame) / rate
            return [0.1234567890123 * sin(2 * .pi * 512 * t), 0.25 * sin(2 * .pi * 64 * t)]
        }
        let source = try AudioClip(stored: signal.withUnsafeBytes { Data($0) }, frames: length, rate: rate, channels: 2)
        let selected = 512..<3072
        let profile = try await ChannelEditing.profile(source.sliced(0..<512), channels: [1], sourceCount: 2)
        let edit = try await ChannelEditing.render(source, channels: [1], range: selected) {
            try await WaveEffect.noise.render($0, values: ["value": 100, "fftSize": 512], clipboard: profile)
        }
        let output = edit.output.interleaved(0..<length)
        #expect(edit.selected == selected && edit.output.frameCount == length)
        #expect((0..<length).allSatisfy { output[2 * $0] == signal[2 * $0] })
        #expect((0..<length).filter { !selected.contains($0) }.allSatisfy { output[2 * $0 + 1] == signal[2 * $0 + 1] })
        let middle = 1024..<2560
        #expect(middle.reduce(0.0) { $0 + abs(output[2 * $1 + 1]) } < middle.reduce(0.0) { $0 + abs(signal[2 * $1 + 1]) } * 0.8)
    }

}

extension ChannelEditingTests {
    @MainActor @Test func selectingChangedAudioRespectsPartialChannelsAndUndo() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "closeGapAfterDelete")
        defaults.set(PostEditFamily.Rule.result.rawValue, forKey: PostEditFamily.deletion.key)
        defaults.set(PostEditFamily.Rule.join.rawValue, forKey: PostEditFamily.effect.key)
        let source = try stereo([1, 2, 3, 4, 5])
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: source, displayName: "Editing", speech: speech, defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: domain) }
        let undo = UndoManager()
        editor.undoManager = undo
        editor.setChannelScope(IndexSet(integer: 0))
        editor.select(2..<5)
        editor.seek(to: 1)
        undo.beginUndoGrouping()
        editor.perform(.deleteSelection)
        await editor.awaitRecordingEdit()
        undo.endUndoGrouping()
        #expect(editor.position == 2)
        #expect(editor.selection == 2..<5)
        #expect(editor.clip.samples(channel: 0, in: 2..<5) == [0, 0, 0])
        #expect(editor.clip.samples(channel: 1, in: 0..<5) == source.samples(channel: 1, in: 0..<5))
        editor.perform(.undo)
        #expect(editor.position == 1)
        #expect(editor.selection == 2..<5)
        #expect(editor.selectedChannels == [0])
        #expect(editor.clip.sampleIdentity == source.sampleIdentity)
        editor.process(name: "Invert") { try AudioEffects.invert($0) }
        await editor.awaitRecordingEdit()
        #expect(editor.selection == 2..<2)
        #expect(editor.position == 2)
        #expect(editor.selectedChannels == [0])
        #expect(editor.clip.samples(channel: 0, in: 0..<5) == [1, 2, -3, -4, -5])
    }

    @Test func pasteFamiliesResolveIndependentlyAndClampOldEnd() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(PostEditFamily.Rule.retain.rawValue, forKey: PostEditFamily.replace.key)
        defaults.set(PostEditFamily.Rule.join.rawValue, forKey: PostEditFamily.paste.key)
        func result(_ command: EditorCommand) -> Range<Int> {
            PostEditFamily.clipboardCommand(command).resolve(defaults: defaults, previous: 3..<10,
                head: 9, result: 3..<5, position: 3, duration: 6).selection
        }
        #expect(result(.paste) == 3..<3)
        #expect(result(.replaceClipboard) == 3..<6)
        #expect(result(.mixClipboard) == 3..<5)
        #expect(result(.overwriteClipboard) == 3..<5)
    }
}
