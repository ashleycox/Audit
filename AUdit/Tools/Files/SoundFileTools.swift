import Darwin
import Foundation

enum ToolFailure: LocalizedError {
    case problem(String)
    var errorDescription: String? { switch self { case .problem(let message): message } }
}

enum BatchEffect: Identifiable, Hashable, Sendable {
    case waveform(WaveEffect)
    case catalog(CatalogEffect)
    case edit(BatchEdit)
    case logic(BatchLogic)

    var definition: EffectDefinition? {
        switch self {
        case .waveform(let type): .basic(type)
        case .catalog(let type): .catalog(type)
        default: nil
        }
    }
    var id: String {
        switch self {
        case .waveform(let effect): "waveform." + effect.rawValue
        case .catalog(let effect): "catalog." + effect.id
        case .edit(let type): "edit." + type.rawValue
        case .logic(let type): "logic." + type.rawValue
        }
    }
    var title: String {
        switch self {
        case .waveform(let effect): effect.rawValue
        case .catalog(let effect): effect.rawValue
        case .edit(let type): type.title
        case .logic(let type): type.title
        }
    }
    var parameters: [EffectParameter] {
        switch self {
        case .waveform(let effect):
            return effect.parameters
        case .catalog(let effect): return effect.parameters
        case .edit(let type): return type.parameters
        case .logic(let type): return type.parameters
        }
    }
    static var choices: [Self] { WaveEffect.allCases.map(Self.waveform) + CatalogEffect.allCases.map(Self.catalog) + BatchEdit.allCases.map(Self.edit) + BatchLogic.allCases.map(Self.logic) }
}

struct BatchStep: Identifiable, Sendable {
    var id = UUID()
    var effect: BatchEffect
    var values: [String: Double] = [:]

    func validate(channels: Int? = nil) throws {
        guard values.values.allSatisfy(\.isFinite) else { throw AudioEditError.invalidParameter }
        if let definition = effect.definition {
            guard definition.accepts(values, channels: channels ?? 2) else { throw ToolFailure.problem("Invalid parameters or channel count for ‘" + effect.title + "’.") }
        } else {
            let recognized = Set(effect.parameters.map(\.id))
            // Reject misspelled parameter identifiers from saved or command-line recipes. Missing
            // supported parameters can still use their defaults.
            guard Set(values.keys).isSubset(of: recognized), effect.parameters.allSatisfy({ $0.accepts(values[$0.id] ?? $0.initial) }) else {
                throw AudioEditError.invalidParameter
            }
        }
    }

    func render(_ clip: AudioClip, clipboard: AudioClip?) async throws -> AudioClip {
        try validate(channels: clip.channelCount)
        if let definition = effect.definition {
            guard clip.frameCount > 0 else { throw ToolFailure.problem("‘" + effect.title + "’ requires audio.") }
            if definition.requiresClipboard(values) && (clipboard?.frameCount ?? 0) == 0 { throw ToolFailure.problem("‘" + effect.title + "’ requires a clipboard sample.") }
            return try await definition.render(clip, values: values, clipboard: clipboard)
        }
        guard case .edit(let edit) = effect else { throw AudioEditError.invalidParameter }
        return try edit.render(clip, values: values)
    }
}

enum SoundFileTools {
    static func read(_ url: URL) throws -> AudioClip {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try AudioFiles.read(url)
    }

    @concurrent static func compare(_ first: URL, with second: URL) async throws -> AudioComparison {
        try await SoundAnalysis.compare(read(first), read(second))
    }

    @concurrent static func batch(input: URL, folder: URL, encoding: AudioEncoding, steps: [BatchStep],
                                  clipboard: AudioClip?, settings: EncoderSettings? = nil) async throws -> URL {
        let clip = try await process(try read(input), steps: steps, clipboard: clipboard)
        return try writeNew(clip, name: input.deletingPathExtension().lastPathComponent, folder: folder, encoding: encoding, settings: settings)
    }

    /// CLI, rehearsal and export must interpret conditions identically.
    static func process(_ source: AudioClip, steps: [BatchStep], clipboard: AudioClip?) async throws -> AudioClip {
        try BatchRecipe.validateOrder(steps)
        var clip = source
        var runNext = true
        for step in steps {
            try Task.checkCancellation()
            if !runNext { runNext = true; continue }
            if case .logic(let logic) = step.effect {
                try step.validate()
                runNext = try logic.shouldRunNext(clip, values: step.values)
            } else { clip = try await step.render(clip, clipboard: clipboard) }
        }
        return clip
    }

    @concurrent static func merge(_ urls: [URL], to output: URL, encoding: AudioEncoding, addCues: Bool, settings: EncoderSettings? = nil) async throws {
        guard urls.count >= 2 else { throw ToolFailure.problem("Choose at least two files to merge.") }
        let destination = output.resolvingSymlinksInPath().standardizedFileURL
        let outputID = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        for url in urls {
            let input = url.resolvingSymlinksInPath().standardizedFileURL
            let inputID = try? input.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            if input == destination || (outputID != nil && inputID?.isEqual(outputID) == true) {
                throw ToolFailure.problem("Choose an output file separate from every input recording.")
            }
        }
        let first = try read(urls[0])
        let spool = try AudioSpool(sampleRate: first.sampleRate, channels: first.channelCount)
        var markers: [AudioClip.Cue] = []
        var origin = 0
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let item = index == 0 ? first : try read(url)
            let clip = try item.converted(toSampleRate: first.sampleRate, channels: first.channelCount)
            // Check the accumulated timeline length before placing markers or concatenating another
            // source.
            guard clip.frameCount <= Int.max - origin else { throw AudioEditError.invalidRange }
            // A chapter at the input start already marks the join. Avoid
            // generating a second, unrepresentable chapter at the same time.
            if addCues && !clip.cuePoints.contains(where: { $0.frame == 0 }) {
                markers.append(.init(frame: origin, name: url.deletingPathExtension().lastPathComponent))
            }
            markers += clip.cuePoints.map { .init(frame: origin + $0.frame, name: $0.name) }
            for start in stride(from: 0, to: clip.frameCount, by: 8192) {
                try Task.checkCancellation()
                try spool.append(clip.interleaved(start..<(start + min(8192, clip.frameCount - start))))
            }
            origin += clip.frameCount
        }
        var merged = try spool.finish()
        merged.sourceFormat = first.sourceFormat
        merged.sourceFormat?.invalidateProgrammeLevels()
        merged.cuePoints = markers.sorted(by: { $0.frame < $1.frame })
        try await AudioExport.write(merged, url: output, codec: encoding, settings: settings)
    }

    static func sections(frames: Int, cues: [Int]) -> [Range<Int>] {
        guard frames > 0 else { return [] }
        let cuts = [0] + Set(cues.filter { $0 > 0 && $0 < frames }).sorted() + [frames]
        return zip(cuts, cuts.dropFirst()).map { $0..<$1 }
    }

    @concurrent static func split(_ clip: AudioClip, interval: Range<Int>, number: Int,
                                  name: String, folder: URL, encoding: AudioEncoding, settings: EncoderSettings? = nil) async throws -> URL {
        guard !interval.isEmpty, interval.lowerBound >= 0, interval.upperBound <= clip.frameCount else { throw AudioEditError.invalidRange }
        let number = number.formatted(.number.grouping(.never).precision(.integerLength(3...)))
        return try writeNew(clip.sliced(interval), name: name + " " + number, folder: folder, encoding: encoding, settings: settings)
    }

    /// Encode and validate first. RENAME_EXCL claims a new name atomically even
    /// if another export creates the same name while the encoder is running.
    static func writeNew(_ clip: AudioClip, name: String, folder: URL, encoding: AudioEncoding, settings: EncoderSettings?, requireExactName: Bool = false) throws -> URL {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let stage = folder.appending(path: "." + UUID().uuidString).appendingPathExtension(encoding.fileExtension)
        defer { try? FileManager.default.removeItem(at: stage) }
        try AudioFiles.write(clip, to: stage, encoding: encoding, settings: settings)
        var sequence = 1
        let base = name.replacingOccurrences(of: "/", with: "-")
        while true {
            try Task.checkCancellation()
            let candidate = folder.appending(path: sequence == 1 ? base : "\(base) (\(sequence))").appendingPathExtension(encoding.fileExtension)
            let result = stage.withUnsafeFileSystemRepresentation { source in
                candidate.withUnsafeFileSystemRepresentation { destination in
                    renameatx_np(AT_FDCWD, source!, AT_FDCWD, destination!, UInt32(RENAME_EXCL))
                }
            }
            if result == 0 { return candidate }
            guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            guard !requireExactName else {
                throw ToolFailure.problem("The output name is now in use. Retry to check for a free name.")
            }
            sequence += 1
        }
    }
}
