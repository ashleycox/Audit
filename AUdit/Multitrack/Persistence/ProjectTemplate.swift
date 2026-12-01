import Foundation

struct ProjectTemplate: Codable, Identifiable {
    let name: String
    let sampleRate: Double
    let tracks: [TimelineTrack]
    let folders: [TrackFolder]
    let masterGain: Double
    let masterInserts: [PluginInsert]
    var id: String { name }

    init(name: String, project: TimelineProject) {
        self.name = name
        sampleRate = project.sampleRate
        folders = project.folders
        masterGain = project.masterGainDB
        masterInserts = project.masterInserts
        tracks = project.tracks.map { source in
            var track = source
            track.format = project.format(of: source)
            track.regions = []
            track.retainedEnd = 0
            track.combinedSources = nil
            track.combinedFolders = nil
            track.armed = false
            return track
        }
    }

    var project: TimelineProject {
        TimelineProject(sampleRate: sampleRate, tracks: tracks, masterGainDB: masterGain,
                        masterInserts: masterInserts, folders: folders)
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

    static func newProject(in defaults: UserDefaults = .standard) -> TimelineProject {
        if let name = defaults.string(forKey: "newProjectTemplate"),
           let templates = try? templates(in: defaults),
           let template = templates.first(where: { $0.name == name }) { return template.project }
        let rate = defaults.integer(forKey: "newProjectRate")
        return TimelineProject(sampleRate: Double(rates.contains(rate) ? rate : 48_000))
    }
}
