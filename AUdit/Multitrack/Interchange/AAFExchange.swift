import Foundation

/// AAF stored objects carry a stream of (property ID, storage form, byte
/// count) triples followed by their values. Retain unknown fields and the
/// static type dictionary when editing the standard external-PCM schema.
private extension CompoundDocument {
    func child(_ name: String) throws -> Self {
        guard let item = children?.first(where: { $0.name == name }) else { throw Self.invalid }
        return item
    }

    mutating func replace(_ item: Self) throws {
        guard let index = children?.firstIndex(where: { $0.name == item.name }) else { throw Self.invalid }
        children?[index] = item
    }

    struct Field {
        let id: UInt16
        let form: UInt16
        var bytes: Data
    }

    func fields() throws -> [Field] {
        guard let bytes = try child("properties").data, bytes.first == 0x4c else { throw Self.invalid }
        let count = Int(try bytes.integer(2, as: UInt16.self))
        var start = 4 + count * 6
        var result = [Field]()
        for i in 0..<count {
            let offset = i * 6 + 4
            let length = Int(try bytes.integer(offset + 4, as: UInt16.self))
            guard start + length <= bytes.count else { throw Self.invalid }
            result.append(Field(id: try bytes.integer(offset, as: UInt16.self), form: try bytes.integer(offset + 2, as: UInt16.self),
                                bytes: bytes.subdata(in: start..<(start + length))))
            start += length
        }
        return result
    }

    func property(_ id: UInt16) throws -> Data? { try fields().first { $0.id == id }?.bytes }

    func text(_ id: UInt16) throws -> String {
        guard let data = try property(id) else { return "" }
        return String(data: data, encoding: .utf16LittleEndian)?.trimmingCharacters(in: .controlCharacters) ?? ""
    }

    mutating func update(_ values: [UInt16: Data]) throws {
        var items = try fields()
        for (id, value) in values {
            guard let i = items.firstIndex(where: { $0.id == id }), value.count <= Int(UInt16.max) else { throw Self.invalid }
            items[i].bytes = value
        }
        var bytes = Data([0x4c, 0x20]) + Data.little(UInt16(items.count))
        for item in items {
            bytes.append(.little(item.id))
            bytes.append(.little(item.form))
            bytes.append(.little(UInt16(item.bytes.count)))
        }
        for item in items { bytes.append(item.bytes) }
        try replace(Self(name: "properties", data: bytes))
    }

    /// Strong-reference vectors use persistent local keys. Order comes from
    /// the index stream, which can differ from directory and key order.
    func vector(_ prefix: String) throws -> [Self] {
        guard let index = try child(prefix + " index").data else { throw Self.invalid }
        let count = Int(try index.integer(0, as: UInt32.self))
        guard count <= (index.count - 12) / 4 else { throw Self.invalid }
        var byKey = [String: Self]()
        for entry in children ?? [] { byKey[entry.name.lowercased()] = entry }
        return try (0..<count).map { i in
            let key = try index.integer(12 + 4 * i, as: UInt32.self)
            guard let item = byKey[prefix.lowercased() + "{" + String(key, radix: 16) + "}"] else { throw Self.invalid }
            return item
        }
    }

    mutating func setObjects(_ prefix: String, _ objects: [Self], mobs: Bool = false) throws {
        children?.removeAll { $0.name.hasPrefix(prefix + "{") || $0.name == prefix + " index" }
        let count = Data.little(UInt32(objects.count))
        var index = count + count + Data.little(UInt32.max)
        if mobs { index.append(contentsOf: [1, 0x44, 32]) }
        for (i, var node) in objects.enumerated() {
            node.name = prefix + "{" + String(i, radix: 16) + "}"
            index.append(.little(UInt32(i)))
            if mobs {
                guard let key = try node.property(0x4401), key.count == 32 else { throw Self.invalid }
                index.append(.little(UInt32(1)))
                index.append(key)
            }
            children?.append(node)
        }
        children?.append(Self(name: prefix + " index", data: index))
    }
}

enum AAFExchange {
    private static func string(_ text: String) -> Data { Data((text + "\0").utf16.flatMap { Data.little($0) }) }
    private static func unique() -> Data {
        var id = UUID().uuid
        return withUnsafeBytes(of: &id) { Data($0) }
    }
    private static func mobID() -> Data {
        Data([6,10,43,52,1,1,1,5,1,1,15,32,19,0,0,0]) + unique()
    }

    /// The bundled schema contains a standard AAF dictionary and empty
    /// example object layouts. Every mob, slot, locator and sequence is
    /// replaced below. No Python interpreter or AAF SDK is needed at runtime.
    static func write(_ timeline: ExchangeTimeline, schema: URL? = nil) throws -> Data {
        guard let url = schema ?? Bundle.main.url(forResource: "AAFSchema", withExtension: "plist") else {
            throw TimelineFailure.invalid("The AAF type dictionary is missing.")
        }
        var root = try PropertyListDecoder().decode(CompoundDocument.self, from: Data(contentsOf: url))
        var header = try root.child("Header-2")
        var content = try header.child("Content-3b03")
        var composition = try content.child("Mobs-1901{0}")
        let sourceTemplate = try content.child("Mobs-1901{1}"), masterTemplate = try content.child("Mobs-1901{2}")
        let sound = try composition.child("Slots-4403{0}"), events = try composition.child("Slots-4403{1}")
        let sequence = try sound.child("Segment-4803")
        let filler = try sequence.child("Components-1001{0}"), clip = try sequence.child("Components-1001{1}")
        let rate = Data.little(UInt32(timeline.rate)) + Data.little(UInt32(1))
        func length(_ n: Int) -> Data { .little(Int64(n)) }
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let date = Data.little(UInt16(now.year ?? 2000)) + Data([now.month, now.day, now.hour, now.minute, now.second, 0].map { UInt8($0 ?? 0) })
        try header.update([0x3b02: date])
        var identity = try header.child("Identifi-ionList-3b06{0}")
        try identity.update([0x3c01: string("AUdit"), 0x3c02: string("AUdit"), 0x3c04: string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"),
                             0x3c05: Data([168,49,99,204,53,161,75,226,175,147,94,132,111,163,145,102]), 0x3c06: date, 0x3c09: unique()])
        try header.replace(identity)
        try composition.update([0x4401: mobID(), 0x4402: string("Timeline"), 0x4404: date, 0x4405: date])
        var mobs = [CompoundDocument](), slots = [CompoundDocument]()
        for lane in timeline.lanes {
            try Task.checkCancellation()
            var slot = sound, seq = sequence
            var parts = [CompoundDocument]()
            var cursor = 0
            func gap(to frame: Int) throws {
                if frame > cursor {
                    var empty = filler
                    try empty.update([0x0202: length(frame - cursor)])
                    parts.append(empty)
                }
            }
            for item in lane.clips {
                try gap(to: item.start)
                cursor = item.start + item.duration
                let sourceID = mobID(), masterID = mobID()
                var source = sourceTemplate, master = masterTemplate
                try source.update([0x4401: sourceID, 0x4402: string(item.url.lastPathComponent), 0x4404: date, 0x4405: date])
                try master.update([0x4401: masterID, 0x4402: string(item.title), 0x4404: date, 0x4405: date])
                var descriptor = try source.child("EssenceDescription-4701")
                var locator = try descriptor.child("Locator-2f01{0}")
                try locator.update([0x4001: string(item.url.absoluteString)])
                try descriptor.replace(locator)
                try descriptor.update([0x3001: rate, 0x3d03: rate, 0x3002: length(item.available),
                                       0x3d07: .little(UInt32(item.channels)), 0x3d0a: .little(UInt16(item.channels * 3)),
                                       0x3d09: .little(UInt32(item.channels * 3 * timeline.rate))])
                try source.replace(descriptor)
                var audioSlot = try source.child("Slots-4403{0}")
                var stream = try audioSlot.child("Segment-4803")
                try stream.update([0x0202: length(item.available)])
                try audioSlot.update([0x4b01: rate])
                try audioSlot.replace(stream)
                try source.replace(audioSlot)
                var masterSlot = try master.child("Slots-4403{0}")
                var link = try masterSlot.child("Segment-4803")
                try link.update([0x0202: length(item.available), 0x1101: sourceID])
                try masterSlot.update([0x4b01: rate])
                try masterSlot.replace(link)
                try master.replace(masterSlot)
                mobs += [source, master]
                var part = clip
                try part.update([0x0202: length(item.duration), 0x1101: masterID, 0x1201: length(item.source),
                                 0x1202: length(item.fadeIn), 0x1204: length(item.fadeOut)])
                parts.append(part)
            }
            try gap(to: lane.length)
            try seq.setObjects("Components-1001", parts)
            try seq.update([0x0202: length(lane.length)])
            try slot.replace(seq)
            try slot.update([0x4801: .little(UInt32(slots.count + 1)), 0x4802: string(lane.name), 0x4b01: rate])
            slots.append(slot)
        }
        if !timeline.markers.isEmpty {
            var slot = events, seq = try events.child("Segment-4803")
            let marker = try seq.child("Components-1001{0}")
            let markers = try timeline.markers.map { cue in
                var part = marker
                try part.update([0x0601: length(cue.frame), 0x0602: string(cue.name)])
                return part
            }
            try seq.setObjects("Components-1001", markers)
            try slot.replace(seq)
            try slot.update([0x4801: .little(UInt32(slots.count + 1)), 0x4901: rate])
            slots.append(slot)
        }
        try composition.setObjects("Slots-4403", slots)
        try content.setObjects("Mobs-1901", [composition] + mobs, mobs: true)
        try header.replace(content)
        try root.replace(header)
        return try root.encoded()
    }

    static func read(_ data: Data, file: URL, rate: Int) throws -> ExchangeTimeline {
        let content = try CompoundDocument.decode(data).child("Header-2").child("Content-3b03")
        let objects = (content.children ?? []).filter { $0.name.hasPrefix("Mobs-1901{") }
        var mobs = [Data: CompoundDocument]()
        for mob in objects {
            if let key = try mob.property(0x4401) { mobs[key] = mob }
        }
        guard let composition = objects.first(where: { $0.classID.count == 16 && $0.classID[7] == 0x35 }) else {
            throw TimelineFailure.invalid("No composition was found in this AAF.")
        }
        var result = ExchangeTimeline(rate: rate)
        for slot in try composition.vector("Slots-4403") {
            try Task.checkCancellation()
            guard let clock = try slot.property(0x4b01) ?? slot.property(0x4901) else { continue }
            let numerator = Double(try clock.integer(0, as: Int32.self)), denominator = Double(try clock.integer(4, as: Int32.self))
            guard numerator > 0, denominator > 0 else { throw AudioEditError.invalidFormat }
            func time(_ node: CompoundDocument, _ id: UInt16) throws -> Int {
                let value = try node.property(id)?.integer(0, as: Int64.self) ?? 0
                return try ExchangeTimeline.frames(Double(value) * denominator * Double(rate) / numerator)
            }
            let sequence = try slot.child("Segment-4803")
            let parts = try sequence.property(0x1001) == nil ? [sequence] : sequence.vector("Components-1001")
            var lane = ExchangeTimeline.Lane(name: try slot.text(0x4802))
            for part in parts {
                if try part.property(0x0601) != nil {
                    result.markers.append(.init(frame: try time(part, 0x0601), name: try part.text(0x0602)))
                    continue
                }
                let duration = try time(part, 0x0202)
                let start = lane.length
                guard start <= Int.max - duration else { throw AudioEditError.invalidRange }
                lane.length += duration
                guard let id = try part.property(0x1101), let master = mobs[id] else {
                    if part.classID[7] != 0x09 && duration > 0 { result.warnings.append("An unsupported AAF component in " + lane.name + " was left as a gap.") }
                    continue
                }
                let number = try part.property(0x1102)?.integer(0, as: UInt32.self) ?? 1
                var source = master
                var offset = try time(part, 0x1201)
                if master.classID[7] == 0x36 {
                    let slots = try master.vector("Slots-4403")
                    guard let link = try slots.first(where: { try $0.property(0x4801)?.integer(0, as: UInt32.self) == number })?.child("Segment-4803"),
                          let key = try link.property(0x1101), let media = mobs[key] else { throw CompoundDocument.invalid }
                    source = media
                    offset += try time(link, 0x1201)
                }
                let descriptor = try source.child("EssenceDescription-4701")
                guard let locator = try descriptor.vector("Locator-2f01").first else {
                    throw TimelineFailure.invalid("This AAF needs external audio media. Export linked WAV files from the source editor.")
                }
                let url = try ExchangeTimeline.link(locator.text(0x4001), relativeTo: file)
                let channels = try descriptor.property(0x3d07)?.integer(0, as: UInt32.self) ?? 1
                lane.clips.append(.init(title: try master.text(0x4402), url: url, start: start, source: offset, duration: duration,
                                        available: try time(descriptor, 0x3002), channels: Int(channels),
                                        fadeIn: try time(part, 0x1202), fadeOut: try time(part, 0x1204)))
            }
            if !lane.clips.isEmpty { result.lanes.append(lane) }
        }
        return result
    }
}
