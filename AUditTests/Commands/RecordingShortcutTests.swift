import Foundation
import Testing
@testable import AUdit

struct RecordingShortcutTests {
    @Test func captureWritesOnlyUnpausedFramesWithinTheSelection() throws {
        // A five-frame budget leaves one writable frame after the first four. The paused request must consume
        // none, and the next callback must be clipped at the exact boundary.
        let gate = try CaptureWriteGate(maximumDuration: 0.005, sampleRate: 1000)
        #expect(gate.accepted(4, written: 0) == 4)
        gate.setPaused(true)
        #expect(gate.accepted(4, written: 4) == 0)
        gate.setPaused(false)
        #expect(gate.accepted(4, written: 4) == 1)
        #expect(gate.accepted(4, written: 5) == 0)
        let unlimited = try CaptureWriteGate(maximumDuration: nil, sampleRate: 48_000)
        #expect(unlimited.accepted(512, written: 1_000_000) == 512)
    }

    @Test func shortAndLongTakesStayInsideSelectedFramesAndChannels() async throws {
        var document = try AudioClip(samples: [[1, 2, 3, 4, 5], [-1, -2, -3, -4, -5]], sampleRate: 1000)
        document.cuePoints = [.init(frame: 2, name: "Marker")]
        let short = try AudioClip(samples: [[7]], sampleRate: 1000)
        let early = try await EditorSession.overwriteRecording(short, in: document, target: 1..<4, channels: [1])
        #expect(early.selected == 1..<2)
        #expect(early.output.interleaved(0..<5) == [1,-1, 2,7, 3,-3, 4,-4, 5,-5])
        #expect(early.output.cuePoints == document.cuePoints)
        let long = try AudioClip(samples: [[10, 11, 12, 13, 14], [20, 21, 22, 23, 24]], sampleRate: 1000)
        let full = try await EditorSession.overwriteRecording(long, in: document, target: 1..<4, channels: [0, 1])
        #expect(full.selected == 1..<4)
        #expect(full.output.interleaved(0..<5) == [1,-1, 10,20, 11,21, 12,22, 5,-5])
    }

    @Test func clipboardMixPreservesFloat64PrecisionAndExtendsAtEnd() throws {
        let lsb = pow(2.0, -43.0)
        let tiny = [lsb, -lsb]
        let original = try AudioClip(stored: tiny.withUnsafeBytes { Data($0) }, frames: 1, rate: 1000, channels: 2)
        let addition = try AudioClip(samples: [[0.5, 0.25], [-0.5, -0.25]], sampleRate: 1000)
        let mix = try ChannelEditing.mix(original, with: addition)
        #expect(mix.interleaved(0..<2) == [0.5 + lsb, -0.5 - lsb, 0.25, -0.25])
    }

    @Test @MainActor func recordingShortcutsHaveDedicatedActions() {
        let store = ShortcutStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        #expect(store.command(for: .init("f9", .control)) == .recordSelection)
        #expect(store.command(for: .init("f8", .control)) == .stopRecording)
        #expect(store.command(for: .init("f7", .control)) == .pauseRecording)
        #expect(store.command(for: .init("f7")) == .pause)
    }
}

extension RecordingShortcutTests {
    @Test func inputLevelRetainsTheExactPrefixAcrossWrapAndIgnoresUnselectedHardwareChannels() throws {
        var samples = [Float]()
        let buffer = try ArmedCapture(plan: .init(trigger: .level, thresholdDB: -6, historySeconds: 0.003),
                                      rate: 1000, channels: 2, route: 1..<2, limit: 6) { pointer, count, _ in
            samples += UnsafeBufferPointer(start: pointer, count: count * 2)
            return 0
        }
        let before: [Float] = (0..<4098).flatMap { [Float($0), Float(0.1)] }
        #expect(before.withUnsafeBufferPointer { buffer.receive($0.baseAddress!, frames: 4098, paused: false) } == 0)
        #expect(buffer.frameCount == 0)
        let after: [Float] = [4098, 0, 4099, -0.7, 4100, 0.4, 4101, 0, 4102, 0.3]
        #expect(after.withUnsafeBufferPointer { buffer.receive($0.baseAddress!, frames: 5, paused: false) } == 0)
        #expect(buffer.received == 4103)
        #expect(buffer.frameCount == 6)
        buffer.finish()
        #expect(samples == [4096, 0.1, 4097, 0.1, 4098, 0, 4099, -0.7, 4100, 0.4, 4101, 0])
    }

    @Test func lateWithinBlockTriggerWithoutHistoryRetainsFirstLoudSample() throws {
        var samples = [Float]()
        let buffer = try ArmedCapture(plan: .init(trigger: .level, historySeconds: 0),
                                      rate: 1000, channels: 1, route: 0..<1, limit: nil) { pointer, count, _ in
            samples += UnsafeBufferPointer(start: pointer, count: count)
            return 0
        }
        let sound: [Float] = [0, 0, 0.9, 0.2]
        #expect(sound.withUnsafeBufferPointer { buffer.receive($0.baseAddress!, frames: 4, paused: false) } == 0)
        buffer.finish()
        #expect(samples == [0.9, 0.2])
    }

    @Test func manualTriggerTruncatesHistoryToPreserveTriggerAndSkipsPausedInput() throws {
        var samples = [Float]()
        let buffer = try ArmedCapture(plan: .init(trigger: .manual), rate: 1000, channels: 1, route: 0..<1,
                                      limit: 3) { pointer, count, _ in
            samples += UnsafeBufferPointer(start: pointer, count: count)
            return 0
        }
        func push(_ sound: [Float], paused: Bool = false) {
            #expect(sound.withUnsafeBufferPointer { buffer.receive($0.baseAddress!, frames: $0.count, paused: paused) } == 0)
        }
        push([1, 2, 3])
        buffer.trigger()
        push([4, 5], paused: true)
        push([6, 7])
        buffer.finish()
        #expect(samples == [2, 3, 6])
    }

    @Test func fullVolumeKeepsPreviouslyWrittenFramesAndReportsFailure() throws {
        let buffer = try ArmedCapture(plan: .init(trigger: .manual), rate: 48_000, channels: 1,
                                      route: 0..<1, limit: nil) { _, _, first in first == 0 ? 0 : -34 }
        buffer.trigger()
        buffer.startWriter()
        let audio = [Float](repeating: 0.25, count: 8192)
        #expect(audio.withUnsafeBufferPointer { buffer.receive($0.baseAddress!, frames: $0.count, paused: false) } == 0)
        buffer.finish()
        #expect(buffer.status == -34)
        #expect(buffer.written == 4096)
    }

    @Test func disarmingBeforeTriggerNeverCommitsTheRollingHistory() throws {
        let buffer = try ArmedCapture(plan: .init(trigger: .manual), rate: 48_000, channels: 1,
                                      route: 0..<1, limit: nil) { _, _, _ in
            Issue.record("Untriggered audio reached the recording file")
            return 0
        }
        let audio = [Float](repeating: 0.4, count: 1024)
        #expect(audio.withUnsafeBufferPointer { buffer.receive($0.baseAddress!, frames: $0.count, paused: false) } == 0)
        buffer.finish()
        #expect(buffer.written == 0)
    }
}
