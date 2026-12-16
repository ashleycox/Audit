import Foundation

extension TimelineProject {
    /// Render track outputs from timeline zero, after their inserts, position and faders.
    /// The master is applied once, when these outputs join the rest of the project.
    func trackMix(_ ids: Set<UUID>, honourAudibility: Bool) -> Self {
        var result = self
        let candidates = honourAudibility ? audibleTracks : tracks
        result.tracks = candidates.filter { ids.contains($0.id) }
        let included = Set(result.tracks.map(\.id))
        for index in result.tracks.indices {
            result.tracks[index].isolateOutput(among: included)
            result.tracks[index].muted = false
            result.tracks[index].solo = false
        }
        result.masterInserts = []
        result.masterGainDB = 0
        return result
    }

    @concurrent func convertTrack(_ id: UUID, to layout: TrackFormat) async throws -> Self {
        guard let index = tracks.firstIndex(where: { $0.id == id }), !tracks[index].locked else {
            throw TimelineFailure.invalid("Select an unlocked track to convert.")
        }
        var result = self
        let track = tracks[index]
        var replacements = [UUID: UUID]()
        for (offset, region) in track.regions.enumerated() {
            guard let audio = assets[region.asset] else { throw AudioEditError.unreadableAudio }
            // Several regions can reference the same source. Convert that asset once and redirect
            // all affected references.
            if replacements[region.asset] == nil {
                let key = UUID()
                result.assets[key] = try audio.convertedTrackAudio(from: format(of: track), to: layout)
                replacements[region.asset] = key
            }
            if let replacement = replacements[region.asset] { result.tracks[index].regions[offset].asset = replacement }
        }
        result.tracks[index].format = layout
        if layout == .mono {
            for slot in result.tracks[index].inserts.indices { result.tracks[index].inserts[slot].channelTarget = nil }
        }
        return result
    }

    func movingPassage(_ interval: Range<Int>, from id: UUID, closeGap: Bool) throws -> (Self, UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }), !tracks[index].locked else {
            throw TimelineFailure.invalid("Select an unlocked track.")
        }
        var destination = tracks[index]
        destination.id = UUID()
        destination.name += " Selection"
        destination.regions = destination.regions.compactMap { region in
            guard var fragment = region.intersecting(interval) else { return nil }
            fragment.id = UUID()
            return fragment
        }
        guard !destination.regions.isEmpty else { throw TimelineFailure.invalid("Select a passage containing audio on this track.") }
        destination.armed = false
        destination.monitorsInput = false
        destination.combinedSources = nil
        destination.combinedFolders = nil
        destination.retainedEnd = 0
        for index in destination.inserts.indices { destination.inserts[index].id = UUID() }
        var result = self
        // The new track keeps the passage at its original project time.
        try result.delete(interval, in: [id], closeGap: closeGap, rippleNamedRanges: false)
        result.tracks.insert(destination, at: index + 1)
        return (result, destination.id)
    }

    @concurrent func combining(_ ids: Set<UUID>, unavailable: Set<PluginDescriptor>) async throws -> (Self, UUID) {
        let sources = tracks.enumerated().compactMap { ids.contains($0.element.id) ? CombinedSource(index: $0.offset, track: $0.element) : nil }
        guard let first = sources.first, sources.count >= 2, sources.allSatisfy({ !$0.track.locked }) else {
            throw TimelineFailure.invalid("Select two or more unlocked tracks.")
        }
        guard routesContained(in: ids) else {
            throw TimelineFailure.invalid("Select each bus and all tracks feeding it before combining.")
        }
        // Muted destinations still absorb their input. Omitting a muted
        // bus entirely would send its members directly to the master.
        var render = self
        render.tracks.removeAll { !ids.contains($0.id) }
        if !tracks.contains(where: { $0.solo && ids.contains($0.id) }) && tracks.contains(where: \.solo) {
            let audible = Set(audibleTracks.map(\.id))
            for index in render.tracks.indices where !audible.contains(render.tracks[index].id) {
                render.tracks[index].muted = true
            }
        }
        render.masterGainDB = 0
        render.masterInserts = []
        guard render.audibleTracks.contains(where: { !$0.regions.isEmpty }), render.duration > 0 else {
            throw TimelineFailure.invalid("At least one selected track must contribute audio to the mix.")
        }
        try render.requireExportPlugins(unavailable)
        let audio = try await TimelineMixer.render(render)
        try Task.checkCancellation()
        let key = UUID()
        let name = first.track.name + " Mix"
        let region = TimelineRegion(asset: key, name: name, start: 0, source: 0..<audio.frameCount)
        // Keep the combined strip inside a folder only when all sources came from that folder. Save
        // the source hierarchy separately for later restoration.
        let sameFolder = sources.allSatisfy { $0.track.folderID == first.track.folderID }
        let solo = sources.contains { $0.track.solo && !$0.track.muted }
        var track = TimelineTrack(name: name, regions: [region], solo: solo, folderID: sameFolder ? first.track.folderID : nil,
                                  format: .stereo, combinedSources: sources)
        var folderIDs = Set<UUID>()
        for source in sources {
            var parent = source.track.folderID
            while let id = parent, folderIDs.insert(id).inserted {
                parent = folders.first { $0.id == id }?.parentID
            }
        }
        track.combinedFolders = folders.filter { folderIDs.contains($0.id) }
        track.retainedEnd = sources.map(\.track.duration).max() ?? 0
        var result = self
        result.assets[key] = audio
        result.tracks.removeAll { ids.contains($0.id) }
        result.tracks.insert(track, at: first.index)
        return (result, track.id)
    }

    func restoringSources(of id: UUID) throws -> (Self, Set<UUID>) {
        guard let index = tracks.firstIndex(where: { $0.id == id }), !tracks[index].locked,
              let sources = tracks[index].combinedSources, !sources.isEmpty else {
            throw TimelineFailure.invalid("Select the unlocked combined track to restore its sources.")
        }
        guard !busIDs.contains(id) else {
            throw TimelineFailure.invalid("Redirect the tracks feeding this bus before restoring its sources.")
        }
        var result = self
        for folder in tracks[index].combinedFolders ?? [] where !result.folders.contains(where: { $0.id == folder.id }) {
            result.folders.append(folder)
        }
        result.tracks.remove(at: index)
        // Restore in the saved visual order and clamp positions to the current list. Other tracks
        // may have been removed since the combination.
        for source in sources.sorted(by: { $0.index < $1.index }) {
            var original = source.track
            if let folder = original.folderID, !result.folders.contains(where: { $0.id == folder }) { original.folderID = nil }
            result.tracks.insert(original, at: min(source.index, result.tracks.count))
        }
        return (result, Set(sources.map(\.track.id)))
    }

    @concurrent func splitting(_ id: UUID, into layout: TrackFormat, unavailable: Set<PluginDescriptor>) async throws -> (Self, Set<UUID>) {
        guard let index = tracks.firstIndex(where: { $0.id == id }), !tracks[index].locked,
              format(of: tracks[index]) == .stereo else { throw TimelineFailure.invalid("Select an unlocked stereo track.") }
        guard !busIDs.contains(id) else {
            throw TimelineFailure.invalid("Redirect the tracks feeding this bus before splitting it.")
        }
        let original = tracks[index]
        let render = trackMix([id], honourAudibility: false)
        try render.requireExportPlugins(unavailable)
        var result = self
        var regions = original.regions
        var renderedID: UUID?
        // A plain stereo recording can be split at its stored precision, keeping
        // every region and fade. A processed strip needs the actual rack output.
        let hasProcessing = original.pan != 0 || original.depth != 0 || original.inserts.contains { !$0.bypassed }
            || render.automatedMix
        if hasProcessing {
            let audio = try await TimelineMixer.render(render)
            let key = UUID()
            result.assets[key] = audio
            renderedID = key
            regions = [TimelineRegion(asset: key, name: original.name, start: 0, source: 0..<audio.frameCount)]
        }
        var children = [TimelineTrack]()
        for side in 0..<2 {
            let name = original.name + (side == 0 ? " Left" : " Right")
            var child = TimelineTrack(name: name, retainedEnd: original.retainedEnd, gainDB: hasProcessing ? 0 : original.gainDB,
                                      pan: layout == .mono ? (side == 0 ? -1 : 1) : 0, muted: original.muted,
                                      solo: original.solo, folderID: original.folderID, format: layout)
            // Gain, pan and effects are already printed when processed.
            // The post-fader sends remain live on both child tracks.
            if let route = original.automation {
                child.automation = TrackAutomation(send: route.send, output: route.output, sends: route.sends)
            }
            var assigned = [UUID: UUID]()
            for var region in regions {
                if assigned[region.asset] == nil {
                    guard let source = result.assets[region.asset] else { throw AudioEditError.unreadableAudio }
                    let stereo = try source.convertedTrackAudio(from: .stereo, to: .stereo)
                    let mono = try stereo.selectingChannels([side])
                    let key = UUID()
                    if layout == .mono { result.assets[key] = mono }
                    else {
                        let silence = try AudioClip.silence(frames: mono.frameCount, sampleRate: sampleRate, channels: 2)
                        var isolated = try silence.replacingChannels([side], with: mono)
                        isolated.cuePoints = mono.cuePoints
                        result.assets[key] = isolated
                    }
                    assigned[region.asset] = key
                }
                guard let key = assigned[region.asset] else { throw AudioEditError.unreadableAudio }
                region.id = UUID()
                region.asset = key
                child.regions.append(region)
            }
            children.append(child)
        }
        if let renderedID { result.assets.removeValue(forKey: renderedID) }
        result.tracks.replaceSubrange(index...index, with: children)
        return (result, Set(children.map(\.id)))
    }
}


extension TimelineProject {
    @concurrent func conversionPreview(trackID: UUID, within interval: Range<Int>, to layout: TrackFormat) async throws -> AudioClip {
        var mix = trackMix([trackID], honourAudibility: false)
        guard let track = mix.tracks.first else { throw TimelineFailure.invalid("Select a track to preview.") }
        if layout == .mono, track.regions.allSatisfy({ region in
            guard let audio = mix.assets[region.asset] else { return false }
            return audio.channelCount <= 2
        }) {
            // Native mono and stereo sources use the same average on the track
            // bus as in the written conversion. A short preview needs no new media.
            mix.tracks[0].format = .mono
            for slot in mix.tracks[0].inserts.indices { mix.tracks[0].inserts[slot].channelTarget = nil }
        } else {
            mix = try await mix.convertTrack(trackID, to: layout)
        }
        let range = interval.clamped(to: 0..<mix.duration)
        guard !range.isEmpty else { throw TimelineFailure.invalid("Choose a passage on the track to hear the conversion.") }
        return try await TimelineMixer.render(mix, within: range)
    }
}
