import Foundation

/// A gap in the primary storyline anchors independent audio lanes. Offsets
/// stay in rational seconds so clip boundaries need no video-frame rounding.
enum FinalCutExchange {
    private static let invalid = TimelineFailure.invalid("The Final Cut Pro XML file contains an invalid source or time range.")

    static func write(_ timeline: ExchangeTimeline) throws -> Data {
        func element(_ name: String, _ values: [String: String], in parent: XMLElement? = nil) -> XMLElement {
            let node = XMLElement(name: name)
            node.setAttributesWith(values)
            parent?.addChild(node)
            return node
        }
        func time(_ frame: Int) -> String { "\(frame)/\(timeline.rate)s" }
        let root = element("fcpxml", ["version": "1.10"])
        let resources = element("resources", [:], in: root)
        _ = element("format", ["id": "r1", "name": "FFVideoFormat1080p25", "frameDuration": "1/25s",
                               "width": "1920", "height": "1080"], in: resources)
        let project = element("project", ["name": "Timeline"], in: root)
        var attrs = ["format": "r1", "duration": time(timeline.duration), "tcStart": "0s", "audioLayout": "stereo"]
        let rates = [32000: "32k", 44100: "44.1k", 48000: "48k", 88200: "88.2k", 96000: "96k", 176400: "176.4k", 192000: "192k"]
        attrs["audioRate"] = rates[timeline.rate]
        let sequence = element("sequence", attrs, in: project)
        let spine = element("spine", [:], in: sequence)
        let gap = element("gap", ["name": "Audio", "start": "0s", "offset": "0s", "duration": time(timeline.duration)], in: spine)
        var number = 1
        for (lane, track) in timeline.lanes.enumerated() {
            for clip in track.clips {
                number += 1
                let id = "r\(number)"
                let base = clip.timestamp < 1 << 52 ? Int(clip.timestamp) : 0
                let asset = element("asset", ["id": id, "name": clip.url.lastPathComponent, "hasAudio": "1", "start": time(base),
                                              "duration": time(clip.available), "audioSources": "1", "audioChannels": String(clip.channels),
                                              "audioRate": String(timeline.rate)], in: resources)
                _ = element("media-rep", ["kind": "original-media", "src": clip.url.absoluteString], in: asset)
                let child = element("asset-clip", ["ref": id, "name": clip.title, "lane": String(-lane - 1),
                                                   "offset": time(clip.start), "start": time(base + clip.source),
                                                   "duration": time(clip.duration), "srcEnable": "audio"], in: gap)
                if clip.gain != 0 || clip.fadeIn > 0 || clip.fadeOut > 0 {
                    let volume = element("adjust-volume", ["amount": "\(clip.gain)dB"], in: child)
                    let parameter = element("param", ["name": "amount", "value": "\(clip.gain)dB"], in: volume)
                    if clip.fadeIn > 0 { _ = element("fadeIn", ["duration": time(clip.fadeIn), "type": "linear"], in: parameter) }
                    if clip.fadeOut > 0 { _ = element("fadeOut", ["duration": time(clip.fadeOut), "type": "linear"], in: parameter) }
                }
                let map = clip.channelMap.isEmpty ? Array(0..<clip.channels) : clip.channelMap
                _ = element("audio-channel-source", ["srcCh": map.map { String($0 + 1) }.joined(separator: ","), "role": track.name], in: child)
            }
        }
        for marker in timeline.markers {
            _ = element("marker", ["start": time(marker.frame), "value": marker.name], in: gap)
        }
        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
    }

    static func read(_ data: Data, file: URL, rate: Int) throws -> ExchangeTimeline {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement(), root.name == "fcpxml",
              let sequence = try root.nodes(forXPath: ".//project/sequence").first as? XMLElement,
              let spine = sequence.elements(forName: "spine").first else { throw invalid }
        func attr(_ node: XMLElement?, _ name: String) -> String? { node?.attribute(forName: name)?.stringValue }
        func frames(_ string: String?) throws -> Int {
            guard let string else { return 0 }
            let values = string.dropLast().split(separator: "/", omittingEmptySubsequences: false)
            guard string.last == "s", (1...2).contains(values.count), let n = Double(values[0]),
                  let d = Double(values.count == 2 ? values[1] : "1"), d > 0 else { throw invalid }
            return try ExchangeTimeline.frames(n * Double(rate) / d)
        }
        var timeline = ExchangeTimeline(rate: rate)
        var assets = [String: XMLElement]()
        for node in try root.nodes(forXPath: "resources/asset") {
            guard let asset = node as? XMLElement, let id = attr(asset, "id"), assets[id] == nil else { throw invalid }
            assets[id] = asset
        }
        var indices = [String: Int]()
        let duration = try frames(attr(sequence, "duration"))
        func visit(_ parent: XMLElement, origin: Int, depth: Int) throws {
            guard depth < 64 else { throw invalid }
            var cursor = max(0, origin)
            for case let node as XMLElement in parent.children ?? [] {
                try Task.checkCancellation()
                if node.name == "marker" {
                    let frame = try origin + frames(attr(node, "start"))
                    if frame >= 0 { timeline.markers.append(.init(frame: frame, name: attr(node, "value") ?? "")) }
                    continue
                }
                if ["filter-audio", "timeMap", "transition", "ref-clip", "mc-clip"].contains(node.name ?? "") {
                    timeline.warnings.append("Check the original timeline for unsupported " + (node.name ?? "processing") + ".")
                    continue
                }
                guard ["gap", "asset-clip", "clip", "audio", "spine", "video"].contains(node.name ?? "") else { continue }
                let asset = assets[attr(node, "ref") ?? ""]
                let start = try attr(node, "offset").map { try origin + frames($0) } ?? cursor
                let base = try frames(attr(asset, "start"))
                let source = try frames(attr(node, "start") ?? attr(asset, "start"))
                let length = try frames(attr(node, "duration") ?? attr(asset, "duration"))
                guard start >= 0, start <= Int.max - length else { throw invalid }
                cursor = start + length
                if let asset, attr(asset, "hasAudio") != "0", attr(node, "srcEnable") != "video",
                   node.name != "video", attr(node, "enabled") != "0" {
                    let links = asset.elements(forName: "media-rep")
                    let media = links.first { attr($0, "kind") == "original-media" } ?? links.first
                    guard let src = attr(media, "src") ?? attr(asset, "src"), source >= base else { throw invalid }
                    let url = try ExchangeTimeline.link(src, relativeTo: file)
                    let volume = node.elements(forName: "adjust-volume").first
                    let param = volume?.elements(forName: "param").first
                    let map = node.elements(forName: "audio-channel-source").filter { attr($0, "enabled") != "0" }
                    let role = attr(map.first, "role") ?? attr(node, "audioRole") ?? "Audio"
                    let key = (attr(node, "lane") ?? "0") + "/" + role
                    let index = indices[key] ?? timeline.lanes.count
                    if index == timeline.lanes.count {
                        indices[key] = index
                        timeline.lanes.append(.init(name: role, length: duration))
                    }
                    let channels = try map.flatMap { row -> [Int] in
                        try (attr(row, "srcCh") ?? "").split(separator: ",").map {
                            guard let channel = Int($0), (1...256).contains(channel) else { throw invalid }
                            return channel - 1
                        }
                    }
                    let gain = attr(volume, "amount")?.replacingOccurrences(of: "dB", with: "")
                    let item = ExchangeTimeline.Clip(title: attr(node, "name") ?? url.lastPathComponent, url: url,
                        start: start, source: source - base, duration: length, available: try frames(attr(asset, "duration")),
                        channels: Int(attr(asset, "audioChannels") ?? "") ?? 0,
                        fadeIn: try frames(attr(param?.elements(forName: "fadeIn").first, "duration")),
                        fadeOut: try frames(attr(param?.elements(forName: "fadeOut").first, "duration")),
                        gain: gain.flatMap(Double.init) ?? 0, timestamp: UInt64(base), channelMap: channels)
                    timeline.lanes[index].clips.append(item)
                    timeline.lanes[index].length = max(timeline.lanes[index].length, cursor)
                }
                try visit(node, origin: start - source, depth: depth + 1)
            }
        }
        try visit(spine, origin: -frames(attr(sequence, "tcStart")), depth: 0)
        return timeline
    }
}
