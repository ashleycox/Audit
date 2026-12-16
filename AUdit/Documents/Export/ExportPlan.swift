import Foundation

enum ExportScope: String, Codable, CaseIterable, Sendable {
    case sound = "Entire sound"
    case marked = "Waveform selection"
    case project = "Entire project"
    case stems = "Selected tracks individually"
    case selectedMix = "Selected tracks as a mix"

    /// Raw values are also stored in exported setups. Keep them readable by
    /// earlier releases when changing the wording in the sheet.
    var title: String {
        switch self {
        case .sound: "Entire sound"
        case .marked: "Selection"
        case .project: "Project mix"
        case .stems: "Separate selected tracks"
        case .selectedMix: "Mix selected tracks"
        }
    }
}

extension AudioEncoding {
    var exportName: String {
        switch self {
        case .wave: "WAV"
        case .vorbis: "Vorbis"
        case .opus: "Opus"
        default: rawValue.uppercased()
        }
    }
}

struct ExportPlan: Sendable {
    struct File: Sendable {
        let itemIndex: Int
        let components: [String]
        let baseName: String
        let number: Int
        let settings: EncoderSettings
        var relativePath: String { components.joined(separator: "/") }

        static func name(base: String, number: Int, encoding: AudioEncoding) -> String {
            let suffix = (number == 1 ? "" : " (" + String(number) + ")") + "." + encoding.fileExtension
            var prefix = base[...]
            // The limit is measured in bytes and includes the collision suffix and extension. Drop
            // whole characters while making room.
            while prefix.utf8.count + suffix.utf8.count > 255 { prefix = prefix.dropLast() }
            return prefix + suffix
        }
    }

    let source: ExportSource
    let scope: ExportScope
    let interval: ExportInterval
    let items: [ExportSource.Item]
    private(set) var files: [File]
    private(set) var protectedFiles: Set<PublishedFile> = []

    /// Keep the source item indices and the full set of inputs. Reopening
    /// the encoder must never silently broaden a retry to successful files.
    func retrying(_ failures: Set<OutputID>, protecting successes: Set<PublishedFile>) throws -> Self {
        var result = self
        result.files = files.filter { failures.contains($0.outputID) }
        guard result.files.count == failures.count, !result.files.isEmpty else {
            throw ToolFailure.problem("Restore the failed formats or choose All Outputs to start a new export.")
        }
        result.protectedFiles = successes
        return result
    }
    let metadata: [AudioEncoding: ExportMetadataPolicy.Resolution]

    init(source: ExportSource, scope: ExportScope, documentName: String, pattern: String, settings: [EncoderSettings],
         interval: ExportInterval = .init(), metadata: ExportMetadataPolicy = .init(),
         answers: [ExportMetadataPolicy.Field: Bool] = [:]) throws {
        guard !settings.isEmpty else { throw ToolFailure.problem("Check at least one format to export.") }
        for options in settings { try options.validate() }
        let resolved = settings.map { metadata.resolve($0, source: source, answers: answers) }
        self.metadata = Dictionary(resolved.map { ($0.settings.encoding, $0) }, uniquingKeysWith: { first, _ in first })
        let parts = pattern.components(separatedBy: "/")
        guard parts.count <= 32, !parts.contains(where: { $0.isEmpty }) else {
            throw ToolFailure.problem("Enter a relative file name. Use one slash between folder names.")
        }
        self.source = source
        self.scope = scope
        self.interval = scope == .marked ? ExportInterval(time: .brackets) : interval
        let items = try source.items(scope: scope, documentName: documentName, interval: interval)
        self.items = items
        if case .timeline(let project, let ids, _) = source, !project.missingMedia.isEmpty {
            var checked = Set<UUID?>()
            for item in items where interval.time == .namedRanges || checked.insert(item.track).inserted {
                var contribution = item
                if interval.time == .cues && interval.eachInterval { contribution.range = 0..<source.duration }
                _ = try source.scopedMix(project, ids: ids, scope: scope, item: contribution)
            }
        }
        var files: [File] = []
        var claimed = Set<String>()
        var lastNumber: [String: Int] = [:]
        for (index, item) in items.enumerated() {
            for decision in resolved {
                let options = decision.settings
                let codec = options.encoding
                let sectionName = item.cueName.isEmpty ? "Whole" : Self.clean(item.cueName)
                let sectionNumber = String(item.cueNumber)
                let markerName = interval.time == .cues ? sectionName : "Whole"
                let markerNumber = interval.time == .cues ? sectionNumber : "1"
                let values = ["project_name": Self.clean(documentName), "track_name": Self.clean(item.name),
                              "track_number": String(item.number), "format": codec.exportName,
                              "marker_name": markerName, "marker_number": markerNumber,
                              "cue_name": markerName, "cue_number": markerNumber,
                              "range_name": interval.time == .namedRanges ? sectionName : "Whole",
                              "range_number": interval.time == .namedRanges ? sectionNumber : "1"]
                let path = try parts.map { try Self.expand($0, values: values) }
                let folder = Array(path.dropLast())
                let base = path[path.count - 1]
                guard base.utf8.count + 1 + codec.fileExtension.utf8.count <= 255 else {
                    throw ToolFailure.problem("An output file name is too long. Shorten the template.")
                }
                // Treat case variants and canonically equivalent Unicode names as one family when
                // reserving filenames within the plan.
                let family = (folder + [base + "." + codec.fileExtension]).joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()
                var number = lastNumber[family, default: 0]
                var components: [String]
                repeat {
                    number += 1
                    components = folder + [File.name(base: base, number: number, encoding: codec)]
                } while !claimed.insert(components.joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()).inserted
                lastNumber[family] = number
                files.append(.init(itemIndex: index, components: components, baseName: base, number: number, settings: options))
            }
        }
        self.files = files
    }

    private static let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)

    static func clean(_ name: String) -> String {
        let clean = name.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if clean.hasPrefix("~") { return "_" + clean }
        return clean.isEmpty ? "Untitled" : clean
    }

    /// Validate a portable pattern without depending on a particular project
    /// name or preparing any audio. Actual paths are expanded and checked again.
    static func validatePattern(_ pattern: String) throws {
        let keys = ["project_name", "track_name", "track_number", "format", "marker_name", "marker_number",
                    "cue_name", "cue_number", "range_name", "range_number"]
        let values = Dictionary(uniqueKeysWithValues: keys.map { ($0, "1") })
        let parts = pattern.components(separatedBy: "/")
        guard parts.count <= 32 else { throw ToolFailure.problem("Use at most 32 name components.") }
        for part in parts { _ = try expand(part, values: values) }
    }

    /// The File name field is literal, even when a sound happens to be
    /// named “{format}”. Double braces make that name portable in a setup.
    static func literal(_ text: String) -> String {
        text.replacingOccurrences(of: "{", with: "{{").replacingOccurrences(of: "}", with: "}}")
    }

    private static func expand(_ part: String, values: [String: String]) throws -> String {
        var rest = part[...]
        var text = ""
        // Walk the template itself once so braces inside a substituted project or track name remain
        // literal.
        while let brace = rest.firstIndex(where: { $0 == "{" || $0 == "}" }) {
            text += rest[..<brace]
            let next = rest.index(after: brace)
            if next < rest.endIndex, rest[brace] == rest[next] {
                text.append(rest[brace])
                rest = rest[rest.index(after: next)...]
                continue
            }
            guard rest[brace] == "{", let close = rest[brace...].firstIndex(of: "}") else {
                throw ToolFailure.problem("Check the braces in the name template.")
            }
            let token = String(rest[rest.index(after: brace)..<close])
            guard let value = values[token] else { throw ToolFailure.problem("Unknown name token ‘{" + token + "}’.") }
            text += value
            rest = rest[rest.index(after: close)...]
        }
        text += rest
        guard !text.isEmpty, !text.hasPrefix("."), !text.hasPrefix("~"), text.utf8.count <= 255,
              text.rangeOfCharacter(from: unsafe) == nil, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ToolFailure.problem("Use visible folder and file names inside the output directory.")
        }
        return text
    }
}
