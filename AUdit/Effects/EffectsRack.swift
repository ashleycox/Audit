import Foundation

struct RackStep: Codable, Sendable, Identifiable, Equatable {
    enum Processor: Codable, Sendable, Equatable {
        case effect(BuiltInStep)
        case plugin(PluginInsert)
    }
    var id = UUID()
    var processor: Processor
    var ranges: [Range<Int>]
    var channels: [Int]
    var bypassed = false

    var title: String {
        switch processor {
        case .effect(let step): step.title
        case .plugin(let insert): insert.descriptor.name
        }
    }

    @concurrent func process(_ input: AudioClip) async throws -> AudioClip {
        let output: AudioClip
        switch processor {
        case .effect(let step):
            guard let effect = EffectDefinition(title: step.title), !effect.changesFormat,
                  effect.accepts(step.values, channels: input.channelCount), !effect.requiresClipboard(step.values) else {
                throw TimelineFailure.invalid("Check the parameters for " + step.title + ". A rack effect needs a fixed format and a self-contained preset.")
            }
            output = try await EffectChainWindow.render(input, chain: [step], clipboard: nil)
        case .plugin(let insert):
            output = try await PluginRenderer.render(input, inserts: [insert])
        }
        guard output.frameCount == input.frameCount, output.channelCount == input.channelCount,
              output.sampleRate == input.sampleRate else {
            throw TimelineFailure.invalid(title + " changes the length or format. Apply it from the Effects menu.")
        }
        return output
    }
}

struct RackPlan: Codable, Sendable, Equatable {
    var steps: [RackStep] = []
    var bypassed = false
    var frozen = false

    func validate(for clip: AudioClip) throws {
        guard Set(steps.map(\.id)).count == steps.count else { throw AudioEditError.invalidParameter }
        for step in steps {
            guard !step.channels.isEmpty, step.channels.allSatisfy({ (0..<clip.channelCount).contains($0) }),
                  Set(step.channels).count == step.channels.count, !step.ranges.isEmpty,
                  step.ranges.allSatisfy({ !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= clip.frameCount }) else {
                throw AudioEditError.invalidRange
            }
        }
    }

    /// Materialise on a worker. Playback and export consume immutable samples
    /// and never depend on a vendor editor or plug-in being alive.
    @concurrent func render(_ audio: AudioClip) async throws -> AudioClip {
        try validate(for: audio)
        var dry = audio.rack?.dry ?? audio
        dry.cuePoints = audio.cuePoints
        dry.namedRanges = audio.namedRanges
        dry.sourceFormat = audio.sourceFormat
        if steps.isEmpty { return dry }
        var output = dry
        if let cached = audio.rack, cached.plan.steps == steps, cached.plan.bypassed == bypassed {
            output = audio
        } else if !bypassed {
            for step in steps where !step.bypassed {
                for range in step.ranges {
                    try Task.checkCancellation()
                    output = try await ChannelEditing.render(output, channels: step.channels, range: range) { clip in
                        try await step.process(clip)
                    }.output
                }
            }
        }
        // Freezing compacts scattered pages into a single file-backed
        // mapping. The OS may reclaim clean pages between playback passes.
        if frozen && audio.rack?.plan != self {
            let spool = try AudioSpool(sampleRate: output.sampleRate, channels: output.channelCount, diskBacked: true)
            for start in stride(from: 0, to: output.frameCount, by: 8192) {
                try Task.checkCancellation()
                try spool.append(output.interleaved(start..<min(start + 8192, output.frameCount)))
            }
            output = try spool.finish()
        }
        output.cuePoints = dry.cuePoints
        output.namedRanges = dry.namedRanges
        output.sourceFormat = dry.sourceFormat
        output.rack = RackSnapshot(plan: self, dry: dry)
        return output
    }

    /// Lower only the louder preview. For very short or ungated passages
    /// without an integrated reading, use RMS for both sides.
    @concurrent static func matched(_ first: AudioClip, _ second: AudioClip, original: Bool) async throws -> AudioClip {
        var a = try LevelAnalysis.measure(first, loudness: first.channelCount <= 8).level
        var b = try LevelAnalysis.measure(second, loudness: second.channelCount <= 8).level
        if a == nil || b == nil {
            a = try LevelAnalysis.measure(first, loudness: false).level
            b = try LevelAnalysis.measure(second, loudness: false).level
        }
        let clip = original ? first : second
        guard let a, let b, a.isFinite, b.isFinite else { return clip }
        return try AudioEffects.gain(clip, decibels: min(0, original ? b - a : a - b))
    }
}

/// The dry clip never contains a rack. History shares its immutable pages,
/// while each installed version has its own parameters and rendered result.
final class RackSnapshot: Sendable {
    let plan: RackPlan
    let dry: AudioClip
    init(plan: RackPlan, dry: AudioClip) {
        self.plan = plan
        self.dry = dry
    }

    static func read(_ plan: RackPlan, from url: URL, for audio: AudioClip) throws -> RackSnapshot {
        try plan.validate(for: audio)
        let dry = try LinearPCM.read(url)
        guard dry.frameCount == audio.frameCount, dry.channelCount == audio.channelCount,
              dry.sampleRate == audio.sampleRate else { throw AudioEditError.incompatibleFormat }
        return RackSnapshot(plan: plan, dry: dry)
    }

    func sliced(_ range: Range<Int>) -> RackSnapshot? {
        guard !range.isEmpty else { return nil }
        var plan = plan
        plan.steps = plan.steps.compactMap { step in
            var result = step
            result.ranges = step.ranges.compactMap {
                let portion = $0.clamped(to: range)
                return portion.isEmpty ? nil : (portion.lowerBound - range.lowerBound)..<(portion.upperBound - range.lowerBound)
            }
            return result.ranges.isEmpty ? nil : result
        }
        return plan.steps.isEmpty ? nil : RackSnapshot(plan: plan, dry: dry.sliced(range))
    }

    /// A destructive splice owns the samples it replaces. Shift surviving
    /// ranges with their audio and exclude inserted material from old effects,
    /// otherwise reopening and adjusting a step would process the edit twice.
    func replacing(_ range: Range<Int>, with audio: AudioClip) throws -> RackSnapshot? {
        var replacement = audio
        replacement.rack = nil
        let updated = try dry.replacing(range, with: replacement)
        let shift = audio.frameCount - range.count
        var plan = plan
        plan.steps = plan.steps.compactMap { step in
            var result = step
            result.ranges = []
            for part in step.ranges {
                let before = part.clamped(to: 0..<range.lowerBound)
                let after = part.clamped(to: range.upperBound..<dry.frameCount)
                if !before.isEmpty { result.ranges.append(before) }
                if !after.isEmpty { result.ranges.append((after.lowerBound + shift)..<(after.upperBound + shift)) }
            }
            return result.ranges.isEmpty ? nil : result
        }
        return plan.steps.isEmpty ? nil : RackSnapshot(plan: plan, dry: updated)
    }
}
