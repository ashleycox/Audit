import Foundation
import Testing
@testable import AUdit

struct MarkerEditTests {
    @Test @MainActor func trimBeginningAndEndUseMarkersEvenWithACollapsedRange() async throws {
        let source = try AudioClip(samples: [[0, 1, 2, 3, 4], [-1, -2, -3, -4, -5]], sampleRate: 8000)
        let editor = EditorSession(clip: source, displayName: "Trims")
        defer { editor.close() }
        // Trim may finish immediately or hand off a channel edit. Wait
        // for the document to become editable before checking the result.
        func trim(_ command: EditorCommand) async throws {
            editor.perform(command)
            let deadline = ContinuousClock.now + .seconds(3)
            while editor.isBusy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!editor.isBusy)
        }
        // A collapsed selection still represents a valid trim boundary. Content-range commands such as Copy
        // Selection to File need a nonempty interval.
        editor.select(2..<2)
        #expect(editor.canPerform(.trimBeginning) && editor.canPerform(.trimEnd))
        #expect(editor.canPerform(.blendMarker) && !editor.canPerform(.copySelectionToFile))
        try await trim(.trimBeginning)
        #expect(editor.selection == 0..<0 && editor.clip.frameCount == 3)
        #expect(editor.clip.interleaved(0..<3) == [2, -3, 3, -4, 4, -5])
        #expect(!editor.canPerform(.trimBeginning))
        editor.select(0..<2)
        editor.setChannelScope(IndexSet(integer: 0))
        try await trim(.trimEnd)
        #expect(editor.clip.interleaved(0..<3) == [2, -3, 3, -4, 0, -5])
        #expect(editor.selection == 0..<2)
        editor.select(0..<3)
        #expect(!editor.canPerform(.trimEnd) && !editor.canPerform(.blendMarker))
    }

    @Test func blendBothJoinsRemapsCuesAndProtectsNeighbours() async throws {
        var source = try AudioClip(samples: [Array(0..<12).map(Float.init)], sampleRate: 1000)
        source.cuePoints = [.init(frame: 1, name: "Start"), .init(frame: 4, name: "First join"), .init(frame: 11, name: "End")]
        let output = try await ChannelEditing.blend(source, channels: [0], selection: 4..<8, marker: .both, frames: 2, equalPower: false)
        #expect(output.output.interleaved(0..<8) == [0, 1, 2, 5, 6, 9, 10, 11])
        #expect(output.selected == 2..<4)
        #expect(output.output.cueFrames == [1, 2, 7])
        await #expect(throws: AudioEditError.self) {
            try await ChannelEditing.blend(source, channels: [0], selection: 4..<8, marker: .both, frames: 3, equalPower: false)
        }
        let collapsed = try await ChannelEditing.blend(source, channels: [0], selection: 5..<5, marker: .both, frames: 1, equalPower: false)
        #expect(collapsed.output.frameCount == 11 && collapsed.selected == 4..<4)
        #expect(collapsed.output.interleaved(4..<5) == [4.5])
    }

    @Test func copySelectionToFileWritesOnlyTheChosenChannelsAndRebasesCues() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var source = try AudioClip(samples: [[0, 0.125, 0.5, 0.75], [0.5, -0.125, -0.5, -0.75]], sampleRate: 48_000)
        source.cuePoints = [.init(frame: 2, name: "Inside")]
        let url = folder.appending(path: "Selection.wav")
        try await AudioExport.writeSelection(source, range: 1..<3, channels: [1], url: url, codec: .wave)
        let result = try AudioFiles.read(url)
        #expect(result.frameCount == 2 && result.channelCount == 1)
        #expect(result.interleaved(0..<2) == [-0.125, -0.5])
        #expect(result.cuePoints == [.init(frame: 1, name: "Inside")])
        #expect(source.frameCount == 4 && source.cueFrames == [2])
    }
}
