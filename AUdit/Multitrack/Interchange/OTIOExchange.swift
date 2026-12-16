import Foundation

/// OpenTimelineIO stores durations as rational times. Source ranges use
/// the external reference's time base, including a nonzero BWF origin.
enum OTIOExchange {
    typealias Object = [String: Any]

    static func write(_ timeline: ExchangeTimeline) throws -> Data {
        func time(_ value: Int) -> Object {
            ["OTIO_SCHEMA": "RationalTime.1", "rate": timeline.rate, "value": value]
        }
        func range(_ start: Int, _ duration: Int) -> Object {
            ["OTIO_SCHEMA": "TimeRange.1", "start_time": time(start), "duration": time(duration)]
        }
        func item(_ schema: String, _ name: String = "") -> Object {
            ["OTIO_SCHEMA": schema, "name": name, "metadata": Object(), "enabled": true,
             "effects": [Object](), "markers": [Object](), "source_range": NSNull()]
        }
        let tracks = timeline.lanes.map { lane -> Object in
            var track = item("Track.1", lane.name), children = [Object]()
            track["kind"] = "Audio"
            var offset = 0
            func gap(to frame: Int) {
                if frame > offset {
                    var gap = item("Gap.1")
                    gap["source_range"] = range(0, frame - offset)
                    children.append(gap)
                }
            }
            for clip in lane.clips {
                gap(to: clip.start)
                var child = item("Clip.2", clip.title)
                let origin = clip.timestamp < 1 << 52 ? Int(clip.timestamp) : 0
                let reference: Object = ["OTIO_SCHEMA": "ExternalReference.1", "target_url": clip.url.absoluteString,
                                         "available_range": range(origin, clip.available), "metadata": Object(), "name": clip.title]
                child["source_range"] = range(origin + clip.source, clip.duration)
                child["media_references"] = ["DEFAULT_MEDIA": reference]
                child["active_media_reference_key"] = "DEFAULT_MEDIA"
                // OTIO has no standard isolated fade property. A transition
                // would change the overlap with the neighbouring clip.
                child["metadata"] = ["AUdit": ["fadeIn": time(clip.fadeIn), "fadeOut": time(clip.fadeOut),
                                               "gainDB": clip.gain, "channels": clip.channels, "channelMap": clip.channelMap] as Object]
                children.append(child)
                offset = clip.start + clip.duration
            }
            gap(to: lane.length)
            track["children"] = children
            return track
        }
        var stack = item("Stack.1", "Tracks")
        stack["children"] = tracks
        stack["markers"] = timeline.markers.map { marker -> Object in
            ["OTIO_SCHEMA": "Marker.2", "name": marker.name, "metadata": Object(), "color": "GREEN",
             "marked_range": range(marker.frame, 0)]
        }
        let document: Object = ["OTIO_SCHEMA": "Timeline.1", "name": "Timeline", "metadata": Object(),
                                "global_start_time": time(0), "tracks": stack]
        return try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func read(_ data: Data, file: URL, rate: Int) throws -> ExchangeTimeline {
        let invalid = TimelineFailure.invalid("Check the timeline, media references and time ranges in the OTIO file.")
        guard let document = try JSONSerialization.jsonObject(with: data) as? Object,
              let stack = document["tracks"] as? Object, let tracks = stack["children"] as? [Object] else { throw invalid }
        var timeline = ExchangeTimeline(rate: rate)
        func frames(_ value: Any?) throws -> Int {
            guard let time = value as? Object, let n = time["value"] as? Double, let hz = time["rate"] as? Double, hz > 0 else { throw invalid }
            return try ExchangeTimeline.frames(n * Double(rate) / hz)
        }
        func markers(_ item: Object, offset: Int) throws {
            for marker in item["markers"] as? [Object] ?? [] {
                guard let range = marker["marked_range"] as? Object else { continue }
                let frame = try frames(range["start_time"]) + offset
                if frame >= 0 { timeline.markers.append(.init(frame: frame, name: marker["name"] as? String ?? "")) }
            }
        }
        try markers(stack, offset: 0)
        for track in tracks where track["kind"] as? String == "Audio" {
            try Task.checkCancellation()
            var lane = ExchangeTimeline.Lane(name: track["name"] as? String ?? "Audio")
            try markers(track, offset: 0)
            for child in track["children"] as? [Object] ?? [] {
                let kind = child["OTIO_SCHEMA"] as? String ?? ""
                if kind.hasPrefix("Transition.") {
                    if !lane.clips.isEmpty, let duration = try? frames(child["in_offset"]) {
                        let last = lane.clips.count - 1
                        lane.clips[last].fadeOut = min(lane.clips[last].duration, duration)
                    }
                    timeline.warnings.append("Check the transition on " + lane.name + ". Its curve cannot be reproduced exactly.")
                    continue
                }
                let key = child["active_media_reference_key"] as? String ?? "DEFAULT_MEDIA"
                let ref = (child["media_references"] as? [String: Object])?[key] ?? child["media_reference"] as? Object
                let available = ref?["available_range"] as? Object
                guard let range = child["source_range"] as? Object ?? available else { throw invalid }
                let duration = try frames(range["duration"])
                let start = lane.length
                guard duration <= Int.max - start else { throw invalid }
                lane.length += duration
                if kind.hasPrefix("Gap.") { continue }
                guard kind.hasPrefix("Clip."), let link = ref?["target_url"] as? String else { throw invalid }
                let origin = try available.map { try frames($0["start_time"]) } ?? 0
                let source = try frames(range["start_time"]) - origin
                let options = (child["metadata"] as? Object)?["AUdit"] as? Object
                let url = try ExchangeTimeline.link(link, relativeTo: file)
                let item = ExchangeTimeline.Clip(title: child["name"] as? String ?? url.lastPathComponent,
                    url: url, start: start, source: source, duration: duration,
                    available: try available.map { try frames($0["duration"]) } ?? source + duration,
                    channels: options?["channels"] as? Int ?? 0, fadeIn: (try? frames(options?["fadeIn"])) ?? 0,
                    fadeOut: (try? frames(options?["fadeOut"])) ?? 0, gain: options?["gainDB"] as? Double ?? 0,
                    timestamp: UInt64(origin), channelMap: options?["channelMap"] as? [Int] ?? [])
                lane.clips.append(item)
                try markers(child, offset: start - source - origin)
                if let effects = child["effects"] as? [Object], !effects.isEmpty {
                    timeline.warnings.append("Effects on " + item.title + " were omitted.")
                }
            }
            timeline.lanes.append(lane)
        }
        return timeline
    }
}
