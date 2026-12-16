import Foundation
import UniformTypeIdentifiers

enum BatchEdit: String, CaseIterable, Sendable {
    case trim, delete, silence, prepend, append
    var title: String {
        switch self {
        case .trim: "Keep Time Range"
        case .delete: "Delete Time Range"
        case .silence: "Silence Time Range"
        case .prepend: "Prepend Silence"
        case .append: "Append Silence"
        }
    }
    var parameters: [EffectParameter] {
        let duration = EffectParameter("seconds", "Duration (seconds)", 0...604_800, 1)
        return self == .prepend || self == .append ? [duration] : [.init("start", "Start (seconds)", 0...604_800, 0), duration]
    }
    func render(_ clip: AudioClip, values: [String: Double]) throws -> AudioClip {
        // Recipe values can also arrive from the CLI. Guard the frame
        // conversion before constructing a range or allocating silence.
        guard let count = Int(exactly: ((values["seconds"] ?? 1) * clip.sampleRate).rounded()), count >= 0,
              count <= Int.max - clip.frameCount else { throw AudioEditError.invalidRange }
        // Insertion commands use a zero-width interval so clip metadata can
        // follow the normal insert mapping.
        if self == .prepend || self == .append {
            let position = self == .prepend ? 0 : clip.frameCount
            let insert = try AudioClip.silence(frames: count, sampleRate: clip.sampleRate, channels: clip.channelCount)
            return try clip.replacing(position..<position, with: insert)
        }
        guard let frame = Int(exactly: ((values["start"] ?? 0) * clip.sampleRate).rounded()), frame >= 0 else {
            throw AudioEditError.invalidRange
        }
        let first = min(clip.frameCount, frame)
        let range = first..<(first + min(count, clip.frameCount - first))
        switch self {
        case .trim: return clip.sliced(range)
        case .delete, .silence:
            var replacement = try AudioClip.silence(frames: self == .silence ? range.count : 0, sampleRate: clip.sampleRate, channels: clip.channelCount)
            if self == .silence { replacement.cuePoints = clip.sliced(range).cuePoints }
            return try clip.replacing(range, with: replacement)
        case .prepend, .append: throw AudioEditError.invalidParameter
        }
    }
}

enum BatchLogic: String, CaseIterable, Sendable {
    case skipShort, skipLong, nextMono, nextStereo, nextAboveRate
    var title: String {
        switch self {
        case .skipShort: "Skip File If Shorter Than"
        case .skipLong: "Skip File If Longer Than"
        case .nextMono: "Apply Next Step Only to Mono"
        case .nextStereo: "Apply Next Step Only to Stereo"
        case .nextAboveRate: "Apply Next Step Above Sample Rate"
        }
    }
    var parameters: [EffectParameter] {
        switch self {
        case .nextMono, .nextStereo: []
        case .skipLong, .skipShort: [.init("seconds", "Duration (seconds)", 0...604_800, 1)]
        case .nextAboveRate: [.init("rate", "Sample rate (Hz)", 1...768_000, 44_100)]
        }
    }
    var requiresNext: Bool { self != .skipLong && self != .skipShort }
    func shouldRunNext(_ clip: AudioClip, values: [String: Double]) throws -> Bool {
        let duration = Double(clip.frameCount) / clip.sampleRate
        switch self {
        case .skipShort, .skipLong:
            let limit = values["seconds"] ?? 1
            if self == .skipShort ? duration < limit : duration > limit { throw BatchSkip(reason: title + " \(limit.formatted()) seconds") }
            return true
        case .nextMono: return clip.channelCount == 1
        case .nextStereo: return clip.channelCount == 2
        case .nextAboveRate: return clip.sampleRate > (values["rate"] ?? 44_100)
        }
    }
}

struct BatchSkip: LocalizedError {
    let reason: String
    var errorDescription: String? { "Skipped · " + reason }
}

struct BatchRecipe: Codable, Sendable {
    private var version = 1
    private var format: String
    private var settings: EncoderSettings?
    private struct Entry: Codable, Sendable {
        var operation: String
        var values: [String: Double]
    }
    private var operations: [Entry]

    init(encoding: AudioEncoding, steps: [BatchStep], settings: EncoderSettings? = nil) {
        self.settings = settings
        format = encoding.rawValue
        operations = steps.map { Entry(operation: $0.effect.id, values: $0.values) }
    }

    func unpack() throws -> (AudioEncoding, [BatchStep], EncoderSettings?) {
        guard version == 1, let encoding = AudioEncoding(rawValue: format) else { throw ToolFailure.problem("Unknown batch recipe version or output encoding.") }
        guard settings == nil || settings?.encoding == encoding else { throw ToolFailure.problem("The recipe encoder settings do not match its format.") }
        try settings?.validate()
        let steps = try operations.map { entry in
            guard let type = BatchEffect.choices.first(where: { $0.id == entry.operation }) else {
                throw ToolFailure.problem("Unknown batch operation ‘\(entry.operation)’.")
            }
            let step = BatchStep(effect: type, values: entry.values)
            try step.validate()
            return step
        }
        try Self.validateOrder(steps)
        return (encoding, steps, settings)
    }

    static func validateOrder(_ steps: [BatchStep]) throws {
        for index in steps.indices {
            guard case .logic(let condition) = steps[index].effect, condition.requiresNext else { continue }
            guard index + 1 < steps.count else { throw ToolFailure.problem("Add an operation after ‘\(condition.title)’.") }
            if case .logic = steps[index + 1].effect { throw ToolFailure.problem("‘\(condition.title)’ must be followed by an edit or effect.") }
        }
    }

    @concurrent static func read(_ url: URL) async throws -> (AudioEncoding, [BatchStep], EncoderSettings?) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let recipe = try JSONDecoder().decode(BatchRecipe.self, from: Data(contentsOf: url))
        return try recipe.unpack()
    }

    @concurrent func write(_ url: URL) async throws {
        _ = try unpack()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

enum BatchInputs {
    static let audioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "flac", "mp3", "aac", "m4a", "alac", "caf", "ogg", "oga", "opus"]

    @concurrent static func files(in folder: URL, recursive: Bool) async throws -> [URL] {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var remaining = [folder], files: [URL] = []
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .isPackageKey, .contentTypeKey]
        while let directory = remaining.popLast() {
            try Task.checkCancellation()
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) {
                let values = try url.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true, values.isPackage != true else { continue }
                if values.isDirectory == true { if recursive { remaining.append(url) }; continue }
                if values.isRegularFile == true,
                   values.contentType?.conforms(to: .audio) == true || audioExtensions.contains(url.pathExtension.lowercased()) {
                    files.append(url)
                }
            }
        }
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
