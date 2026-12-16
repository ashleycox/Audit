import Foundation

/// Keep a rule for each source-dependent choice. File URLs, bookmarks,
/// project IDs and sample positions never belong in a reusable setup.
struct ExportSetup: Codable, Equatable, Identifiable, Sendable {
    enum Verification: String, CaseIterable, Codable, Sendable {
        case automatic = "When a delivery target is set"
        case always = "Always"
        case never = "Never"
    }

    static let key = "export.setups"
    @MainActor static let entries: [SettingEntry] = [
        .init(pane: .files, key: key, label: "Export setups", factory: Data(),
              keywords: "export multiple formats delivery preset names scope collision verification")
    ]

    let name: String
    let formats: [EncoderSettings]
    let scope: ExportScope
    let time: ExportTimeRange
    let firstBoundary: Int?
    let lastBoundary: Int?
    let eachInterval: Bool
    let namedRangeIndices: [Int]?
    let padStems: Bool
    let pattern: String
    let collision: ExportCollision
    let verification: Verification
    let metadata: ExportMetadataPolicy?
    var id: String { name.precomposedStringWithCanonicalMapping.lowercased() }

    var description: String {
        var summary = [formats.map(\.encoding.exportName).joined(separator: ", ")]
        if scope != .sound { summary.append(scope.title) }
        summary.append(time.title(for: scope))
        if time == .cues {
            if eachInterval { summary.append("Each interval") }
            else {
                let start = firstBoundary.map { String($0 + 1) } ?? "first"
                let end = lastBoundary.map { String($0 + 1) } ?? "last"
                summary.append("Boundaries \(start) to \(end)")
            }
        }
        if let namedRangeIndices { summary.append("Ranges " + namedRangeIndices.map { String($0 + 1) }.joined(separator: ", ")) }
        if padStems { summary.append("Common end") }
        if let metadata {
            for field in ExportMetadataPolicy.Field.allCases where metadata[field] != .encoder {
                summary.append(field.label + " " + metadata[field].rawValue.lowercased())
            }
        }
        summary += [pattern, collision.rawValue, "Verify: " + verification.rawValue.lowercased()]
        return summary.joined(separator: " · ")
    }

    @MainActor init(name: String, options: MultipleExportOptions, verification: Verification) throws {
        let plan = try options.plan.get()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        formats = AudioEncoding.allCases.filter(options.selected.contains).compactMap { options.settings[$0] }
        pattern = options.pattern
        scope = plan.scope
        collision = options.collision
        self.verification = verification
        metadata = options.metadata
        let interval = plan.interval
        time = interval.time
        padStems = scope == .stems && time == .entire && interval.padStems
        eachInterval = time == .cues && interval.eachInterval
        // The explicit end-of-sound choice tracks duration when reused.
        if interval.time == .cues, !interval.eachInterval {
            let cues = options.cueBoundaries
            firstBoundary = cues.firstIndex { $0.frame == interval.firstCue }
            lastBoundary = cues.last?.frame == interval.lastCue ? nil : cues.firstIndex { $0.frame == interval.lastCue }
        } else {
            firstBoundary = nil
            lastBoundary = nil
        }
        if interval.time == .namedRanges, let selected = interval.rangeIDs {
            namedRangeIndices = options.source.namedRanges.enumerated().compactMap { selected.contains($0.element.id) ? $0.offset : nil }
        } else { namedRangeIndices = nil }
        try validate()
    }

    func interval(in source: ExportSource) throws -> ExportInterval {
        guard source.scopes.contains(scope) else {
            throw ToolFailure.problem("Choose a source that supports ‘" + scope.title + "’ before loading this setup.")
        }
        var interval = ExportInterval(time: time, eachInterval: eachInterval, padStems: padStems)
        if time == .cues {
            let cues = source.cueBoundaries
            func frame(at index: Int) throws -> Int {
                guard cues.indices.contains(index) else { throw ToolFailure.problem("The setup needs more markers than this sound has.") }
                return cues[index].frame
            }
            interval.firstCue = try firstBoundary.map(frame)
            interval.lastCue = try lastBoundary.map(frame)
        } else if let indices = namedRangeIndices {
            let ranges = source.namedRanges
            interval.rangeIDs = try Set(indices.map { index in
                guard ranges.indices.contains(index) else { throw ToolFailure.problem("This sound has too few named ranges for the setup.") }
                return ranges[index].id
            })
        }
        return interval
    }

    private func validate() throws {
        let indices = (namedRangeIndices ?? []) + [firstBoundary, lastBoundary].compactMap { $0 }
        guard !name.isEmpty, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              name.rangeOfCharacter(from: .controlCharacters) == nil, name.count <= 128,
              !formats.isEmpty, Set(formats.map(\.encoding)).count == formats.count, scope != .marked,
              indices.allSatisfy({ $0 >= 0 && $0 < Int.max }),
              firstBoundary == nil && lastBoundary == nil || time == .cues && !eachInterval,
              namedRangeIndices == nil || time == .namedRanges && namedRangeIndices?.isEmpty == false else {
            throw ToolFailure.problem("Check the setup name, formats and time range.")
        }
        for format in formats { try format.validate() }
        try ExportPlan.validatePattern(pattern)
    }

    private struct Library: Codable {
        let version: Int
        let setups: [ExportSetup]
    }

    static func decode(_ data: Data) throws -> [Self] {
        if data.isEmpty { return [] }
        let record = try JSONDecoder().decode(Library.self, from: data)
        guard record.version == 1, Set(record.setups.map(\.id)).count == record.setups.count else {
            throw ToolFailure.problem("The export setup library could not be read.")
        }
        for setup in record.setups { try setup.validate() }
        return record.setups
    }

    static func encoded(_ setups: [Self]) throws -> Data {
        guard !setups.isEmpty else { return Data() }
        let sorted = setups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let data = try JSONEncoder().encode(Library(version: 1, setups: sorted))
        _ = try decode(data)
        return data
    }
}
