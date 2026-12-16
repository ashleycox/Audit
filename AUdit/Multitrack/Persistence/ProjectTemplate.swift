import Foundation

struct ProjectTemplate: Codable, Identifiable {
    let name: String
    let sampleRate: Double
    let tracks: [TimelineTrack]
    let folders: [TrackFolder]
    let masterGain: Double
    let masterInserts: [PluginInsert]
    // Optional additions decode earlier libraries without a migration. The
    // payload contains filtered values, never the source project archive.
    let settings: Data?
    let sections: [String]?
    let colours: Bool?
    let monitoring: Bool?
    var id: String { name }

    init(name: String, project: TimelineProject, settings: Data? = nil, sections: [String] = [],
         colours: Bool = false, monitoring: Bool = false, inputs: Bool = true) {
        self.settings = settings
        self.sections = sections
        self.colours = colours
        self.monitoring = monitoring && inputs
        self.name = name
        sampleRate = project.sampleRate
        folders = project.folders
        masterGain = project.masterGainDB
        masterInserts = project.masterInserts
        let setup = project.tracks.filter { $0.takeLane == nil }
        let retained = Set(setup.map(\.id))
        tracks = setup.map { source in
            var track = source
            track.isolateOutput(among: retained)
            track.format = project.format(of: source)
            if !inputs { track.input = nil }
            return Self.emptyTrack(track, colours: colours, monitoring: monitoring && inputs)
        }
    }

    /// Purge alternate media and time-dependent automation, not just the
    /// visible regions. Keep output routing, send amounts and plug-in state.
    private static func emptyTrack(_ source: TimelineTrack, colours: Bool, monitoring: Bool) -> TimelineTrack {
        var track = source
        track.regions = []
        track.retainedEnd = 0
        track.takeLane = nil
        track.combinedSources = nil
        track.combinedFolders = nil
        track.armed = false
        if !monitoring || track.input == nil { track.monitorsInput = false }
        if !colours { track.colour = nil }
        if let old = track.automation {
            let mix = TrackAutomation(output: old.output, sends: old.sends)
            track.automation = mix == TrackAutomation() ? nil : mix
        }
        return track
    }

    var project: TimelineProject {
        // Earlier versions kept take lanes and monitoring state. Reapply
        // safety checks when reading a saved template as well as on capture.
        let setup = tracks.filter { $0.takeLane == nil }
        let retained = Set(setup.map(\.id))
        let safe = setup.map { source in
            var track = Self.emptyTrack(source, colours: colours == true, monitoring: monitoring == true)
            track.isolateOutput(among: retained)
            return track
        }
        return TimelineProject(sampleRate: sampleRate, tracks: safe, masterGainDB: masterGain,
                               masterInserts: masterInserts, folders: folders, preferences: settings)
    }
}

enum DocumentDefaults {
    static let rates = [8_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 384_000]
    static func emptySound(in defaults: UserDefaults = .standard) -> AudioClip {
        let rate = defaults.object(forKey: "newSoundRate") as? Int ?? 44_100
        let channels = defaults.object(forKey: "newSoundChannels") as? Int ?? 1
        return (try? .silence(frames: 0, sampleRate: Double(rate), channels: channels)) ?? .empty
    }

    static func templates(in defaults: UserDefaults) throws -> [ProjectTemplate] {
        guard let stored = defaults.object(forKey: "projectTemplates") else { return [] }
        // Distinguish an absent template list from preferences saved in an unexpected format so the
        // caller can surface corruption.
        guard let data = stored as? Data else { throw CocoaError(.coderReadCorrupt) }
        let templates = try JSONDecoder().decode([ProjectTemplate].self, from: data)
        for template in templates { try template.project.validate() }
        return templates
    }

    /// Resolve the saved name against the same validated library for both
    /// the launch window and the project it creates. A missing template
    /// falls back to the empty project and its own sample rate.
    static func startingTemplate(in defaults: UserDefaults) -> ProjectTemplate? {
        guard let name = defaults.string(forKey: "newProjectTemplate"), !name.isEmpty else { return nil }
        return try? templates(in: defaults).first { $0.name == name }
    }

    static func emptyProjectRate(in defaults: UserDefaults) -> Double {
        let rate = defaults.integer(forKey: "newProjectRate")
        return Double(rates.contains(rate) ? rate : 48_000)
    }

    static func newProject(in defaults: UserDefaults = .standard) -> TimelineProject {
        startingTemplate(in: defaults)?.project ?? TimelineProject(sampleRate: emptyProjectRate(in: defaults))
    }
}
