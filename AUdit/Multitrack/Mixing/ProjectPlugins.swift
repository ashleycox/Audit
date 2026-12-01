import Foundation

extension TimelineProject {
    var pluginDescriptors: Set<PluginDescriptor> {
        Set((masterInserts + tracks.flatMap(\.inserts)).map(\.descriptor))
    }

    func unavailableInsertNames(_ unavailable: Set<PluginDescriptor>, forExport: Bool = false) -> [String] {
        guard !unavailable.isEmpty else { return [] }
        let soloing = tracks.contains(where: \.solo)
        func names(_ inserts: [PluginInsert], owner: String) -> [String] {
            inserts.enumerated().compactMap { index, insert in
                guard unavailable.contains(insert.descriptor), !forExport || !insert.bypassed else { return nil }
                return "\(owner), insert \(index + 1), \(insert.descriptor.name)" + (insert.bypassed ? " (bypassed)" : "")
            }
        }
        let trackNames = tracks.flatMap { track -> [String] in
            // | (soloing && !track.solo))|Export warnings describe the audible mix. Muted tracks
            // and tracks excluded by solo do not contribute their inserts.
            if forExport && (track.muted || (soloing && !track.solo)) { return [] }
            return names(track.inserts, owner: track.name)
        }
        return trackNames + names(masterInserts, owner: "Master")
    }

    /// Only the playback snapshot loses inserts. The document retains the entire original chain.
    func playbackSnapshot(omitting unavailable: Set<PluginDescriptor>) -> Self {
        guard !unavailable.isEmpty else { return self }
        var mix = self
        for index in mix.tracks.indices {
            mix.tracks[index].inserts.removeAll { unavailable.contains($0.descriptor) }
        }
        mix.masterInserts.removeAll { unavailable.contains($0.descriptor) }
        return mix
    }

    func requireExportPlugins(_ unavailable: Set<PluginDescriptor>) throws {
        let names = unavailableInsertNames(unavailable, forExport: true)
        guard names.isEmpty else {
            throw TimelineFailure.invalid("These effects are unavailable. Restore them, or bypass them in their chains before exporting.\n\n" + names.joined(separator: "\n"))
        }
    }
}
