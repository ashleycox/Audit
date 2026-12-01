import Foundation

struct ExportCodecPreview: Sendable {
    struct Input: Sendable {
        struct Choice: Equatable, Sendable {
            let scope: ExportScope
            let item: ExportSource.Item
            let settings: EncoderSettings
        }

        let source: ExportSource
        let choice: Choice

        @concurrent func excerpt() async throws -> AudioClip {
            // Calculate the excerpt limit in source frames. The encoder may produce playback at
            // another sample rate.
            let wanted = (source.rate * 8).rounded(.down)
            guard let limit = Int(exactly: wanted), limit > 0 else { throw AudioEditError.invalidFormat }
            var item = choice.item
            switch source {
            case .waveform:
                let range = item.range ?? (choice.scope == .marked ? source.brackets : 0..<source.duration)
                item.range = Self.initialFrames(of: range, count: limit)
                return try await source.render(item, scope: choice.scope, unavailable: [])
            case .timeline(let project, let ids, _):
                let mix = try source.scopedMix(project, ids: ids, scope: choice.scope, item: item)
                let missing = try await ExportWriter.unavailablePlugins(in: source, scope: choice.scope)
                try Task.checkCancellation()
                try mix.requireExportPlugins(missing)
                let range = item.range ?? 0..<mix.duration
                let initial = Self.initialFrames(of: range, count: limit)
                // An unbounded render can include processor tails beyond the dry duration.
                let requested = item.range == nil && range.count < limit ? nil : initial
                if item.track != nil, let track = mix.tracks.first {
                    // The export only collapses stereo to mono if the full rendered item has identical sides.
                    let stem = try await TimelineMixer.renderStem(mix, within: mix.format(of: track) == .mono ? item.range : requested)
                    return stem.frameCount > limit ? stem.sliced(0..<limit) : stem
                }
                let audio = try await TimelineMixer.render(mix, within: requested)
                return audio.frameCount > limit ? audio.sliced(0..<limit) : audio
            }
        }

        private static func initialFrames(of range: Range<Int>, count: Int) -> Range<Int> {
            range.lowerBound..<(range.lowerBound + min(range.count, count))
        }
    }

    let original: AudioClip
    let encoded: AudioClip

    static func supports(_ codec: AudioEncoding) -> Bool { codec == .aac || codec == .mp3 }

    @concurrent static func prepare(_ input: Input) async throws -> Self {
        let settings = input.choice.settings
        guard supports(settings.encoding) else { throw AudioEditError.invalidParameter }
        let excerpt = try await input.excerpt()
        guard excerpt.frameCount > 0 else { throw ToolFailure.problem("There is no audio to preview.") }
        let original = try settings.prepare(excerpt)
        guard original.frameCount > 0 else { throw ToolFailure.problem("There is no audio to preview at the chosen sample rate.") }
        try Task.checkCancellation()
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appending(path: "Preview").appendingPathExtension(settings.encoding.fileExtension)
        try AudioFiles.write(excerpt, to: file, encoding: settings.encoding, settings: settings)
        let decoded = try AudioFiles.read(file)
        try Task.checkCancellation()
        guard decoded.sampleRate == original.sampleRate, decoded.channelCount == original.channelCount else {
            throw AudioEditError.invalidFormat
        }
        let count = min(original.frameCount, decoded.frameCount)
        guard count > 0 else { throw ToolFailure.problem("There is no audio to preview.") }
        return Self(original: original.sliced(0..<count), encoded: decoded.sliced(0..<count))
    }
}
