import Foundation
import Testing
@testable import AUdit

struct TimingCorrectionTests {
    @Test func fractionalDelayAndPolarity() throws {
        func pulse(_ x: Double) -> Double { exp(-x * x / 8) }
        let original = (0..<80).map { pulse(Double($0) - 35) }
        let delayed = (0..<150).map { -pulse(Double($0) - 45.25) }
        let result = try RecordingMatch.correlate(original, delayed)
        #expect(abs(result.lag - 10.25) < 0.03)
        #expect(result.inverted)
        #expect(result.score > 0.6)
    }

    @Test func silenceIsUncertain() throws {
        let silence = [Double](repeating: 0, count: 300)
        #expect(try RecordingMatch.correlate(silence, silence).score == 0)
    }

    @Test func linkedChannelsAndMarkersFollowManualRamp() async throws {
        let a = (0..<4096).map { Float(sin(Double($0) / 16)) }
        var clip = try AudioClip(samples: [a, a.map { -$0 }], sampleRate: 48000)
        clip.cueFrames = [2048]
        let map = try SpeedPoint.curve([.init(frame: 0, percent: 100), .init(frame: 4096, percent: 120)], frames: 4096)
        let out = try await map.render(clip)
        #expect(out.frameCount == 4506)
        #expect(out.cueFrames == [2150])
        let samples = out.interleaved(0..<out.frameCount)
        #expect(stride(from: 0, to: samples.count, by: 2).allSatisfy { samples[$0] == -samples[$0 + 1] })
    }

    @Test func transferToneReturnsToReference() async throws {
        let samples = (0..<48000).map { Float(0.6 * sin(2 * .pi * 1020 * Double($0) / 48000)) }
        let audio = try AudioClip(samples: [samples], sampleRate: 48000)
        let curve = try await SpeedPoint.measure(audio, channel: 0, reference: 1000)
        let corrected = try await SpeedPoint.curve(curve, frames: audio.frameCount).render(audio)
        let before = try #require(curve.first)
        let after = try await SpeedPoint.measure(corrected, channel: 0, reference: 1000)
        #expect(abs(before.percent - 102) < 0.1)
        #expect(abs(after.map(\.percent).reduce(0, +) / Double(after.count) - 100) < 0.02)
    }
}

extension TimingCorrectionTests {
    @MainActor @Test func reviewWindows() throws {
        let audio = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let model = TimingEditor(command: .alignRecording, source: audio, defaults: .standard)
        let ref = TimingEditor.Reference(id: UUID(), title: "audit-demo.wav", audio: audio, start: 0)
        model.references = [ref]
        model.referenceID = ref.id
        model.anchors = [.init(source: 120.25, target: 100, confidence: 0.96),
                         .init(source: 24022, target: 24000, confidence: 0.24, enabled: false),
                         .init(source: 47024, target: 47000, confidence: 0.98)]
        try inspectEditSheet(TimingEditorView(model: model) {}, "alignment", 800, 555)
        let speed = TimingEditor(command: .restoreSpeed, source: audio, defaults: .standard)
        speed.speeds = [.init(frame: 0, percent: 101), .init(frame: 48000, percent: 99)]
        try inspectEditSheet(TimingEditorView(model: speed) {}, "restore-speed", 800, 555)
    }

    @Test func driftAcrossThreeMatches() async throws {
        let data = (0..<24000).map { Float(sin(Double($0 * $0) * 0.123)) }
        var late = [Float](repeating: 0, count: 24050)
        for i in data.indices { late[i + 10 + (i / 8000)] = -data[i] }
        let reference = try AudioClip(samples: [data], sampleRate: 8000)
        let delayed = try AudioClip(samples: [late], sampleRate: 8000)
        let anchors = try await RecordingMatch.measure(delayed, against: reference, channel: 0, referenceChannel: 0, search: 0.02, interval: 1.5)
        #expect(anchors.count == 3)
        #expect(anchors.allSatisfy { $0.enabled && $0.inverted })
        let map = try TimingMap(anchors)
        #expect(abs(map.target(330) - 320) < 0.05)
        #expect(abs(map.target(23692) - 23680) < 0.05)
    }
}

extension TimingCorrectionTests {
    @MainActor @Test func navigateAndEditAcrossSpeedPages() throws {
        let audio = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let model = TimingEditor(command: .restoreSpeed, source: audio, defaults: .standard)
        model.speeds = (0...400).map { SpeedPoint(frame: $0 * 100, percent: 101) }
        model.position = 39978
        model.findFrame()
        #expect(model.page == 2)
        #expect(model.position == 40000)
        #expect(model.visibleSpeeds.count == 1)
        model.removeSelected()
        #expect(model.page == 1)
        model.showPage(0)
        #expect(model.position == 0)
        model.position = 45000
        model.value = 98
        model.setPoint(update: true)
        #expect(model.speeds.count == 400)
        #expect(model.visibleSpeeds.last?.percent == 98)
        #expect(model.page == 1)
        model.showPage(1)
        try inspectEditSheet(TimingEditorView(model: model) {}, "restore-pages", 800, 555)
    }

    @Test func longCurveExtrapolatesAtConstantSpeedOutsideMeasuredPoints() throws {
        let points = (1...20001).map { SpeedPoint(frame: $0 * 48, percent: 125) }
        let end = 20002 * 48
        let map = try SpeedPoint.curve(points, frames: end)
        for index in [end, 0, 49012, 13, 98012, end - 8, 48] {
            #expect(abs(map.target(index) - Double(index) * 1.25) < 0.0001)
        }
    }
}

extension TimingCorrectionTests {
    @Test func localCompressionLeavesOtherPassagesBitExact() async throws {
        // A tone above half the input Nyquist must be removed only in
        // the portion played at double speed, where it would alias.
        let samples = (0..<8192).map { Float(sin(2 * .pi * 0.38 * Double($0))) }
        let audio = try AudioClip(samples: [samples], sampleRate: 48000)
        let map = try TimingMap([.init(source: 0, target: 0), .init(source: 4096, target: 4096),
                                 .init(source: 8192, target: 6144)])
        let output = try await map.render(audio)
        #expect(output.interleaved(0..<4096) == audio.interleaved(0..<4096))
        #expect(output.interleaved(4200..<6100).allSatisfy { abs($0) < 0.0002 })
    }
}
