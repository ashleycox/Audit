import Foundation

enum MPEG4UserData {
    private struct Box {
        let type: Data
        let payload: Data

        init(_ name: String, _ payload: Data) { self.type = Data(name.utf8); self.payload = payload }
        init(type: Data, payload: Data) { self.type = type; self.payload = payload }
        var encoded: Data {
            var length = UInt32(payload.count + 8).bigEndian
            return withUnsafeBytes(of: &length) { Data($0) } + type + payload
        }
        func isType(_ name: String) -> Bool { type == Data(name.utf8) }
    }

    /// Gapless playback tags describe encoder delay and frame counts. The new
    /// encoder owns these tags even when all of the user's other tags are copied.
    static func userTags(_ encoded: Data) throws -> Data? {
        guard let original = try boxes(encoded).first(where: { $0.isType("udta") }) else { return nil }
        var user = Data()
        for atom in try boxes(original.payload) {
            guard atom.isType("meta") else { user.append(atom.encoded); continue }
            let parts = try metaChildren(atom)
            guard let list = parts.first(where: { $0.isType("ilst") }) else { user.append(atom.encoded); continue }
            let items = try boxes(list.payload).filter { try !isTechnical($0) }
            let extra = parts.contains { !$0.isType("hdlr") && !$0.isType("ilst") }
            if items.isEmpty && !extra { continue }
            let filtered = replacingList(in: atom, parts: parts, items: items)
            user.append(filtered.encoded)
        }
        return user.isEmpty ? nil : Box("udta", user).encoded
    }

    static func combine(user: Data, freshlyEncoded: Data?) throws -> Data {
        guard let fresh = freshlyEncoded,
              let metadata = try boxes(fresh).first,
              let generated = try boxes(metadata.payload).first(where: { $0.isType("meta") }),
              let generatedItems = try metaChildren(generated).first(where: { $0.isType("ilst") }) else { return user }
        // Keep gapless playback information from the fresh encode. Its priming and padding counts
        // belong to the new packet stream, while the user's fields come from the source.
        let technical = try boxes(generatedItems.payload).filter { try isTechnical($0) }
        guard !technical.isEmpty, let source = try boxes(user).first else { return user }
        var elements = try boxes(source.payload)
        if let i = elements.firstIndex(where: { $0.isType("meta") }),
           let items = try metaChildren(elements[i]).first(where: { $0.isType("ilst") }) {
            let parts = try metaChildren(elements[i])
            let original = try boxes(items.payload).filter { try !isTechnical($0) }
            elements[i] = replacingList(in: elements[i], parts: parts, items: original + technical)
        } else {
            elements.append(replacingList(in: generated, parts: try metaChildren(generated), items: technical))
        }
        return Box("udta", concatenate(elements)).encoded
    }

    private static func isTechnical(_ item: Box) throws -> Bool {
        guard item.isType("----") else { return false }
        let fields = try boxes(item.payload)
        guard let ns = fields.first(where: { $0.isType("mean") }),
              let name = fields.first(where: { $0.isType("name") }),
              String(decoding: ns.payload.dropFirst(4), as: UTF8.self) == "com.apple.iTunes" else { return false }
        return ["iTunSMPB", "iTunNORM"].contains(String(decoding: name.payload.dropFirst(4), as: UTF8.self))
    }

    private static func metaChildren(_ meta: Box) throws -> [Box] {
        guard meta.payload.count >= 4 else { throw AudioEditError.unreadableAudio }
        return try boxes(Data(meta.payload.dropFirst(4)))
    }

    private static func replacingList(in meta: Box, parts: [Box], items: [Box]) -> Box {
        let list = Box("ilst", concatenate(items))
        let payload = Data(meta.payload.prefix(4)) + concatenate(parts.map { $0.isType("ilst") ? list : $0 })
        return Box("meta", payload)
    }

    private static func concatenate(_ boxes: [Box]) -> Data {
        boxes.reduce(into: Data()) { $0.append($1.encoded) }
    }

    private static func boxes(_ data: Data) throws -> [Box] {
        var position = 0
        var result = [Box]()
        while position < data.count {
            guard data.count - position >= 8 else { throw AudioEditError.unreadableAudio }
            let encoded = data[position..<(position + 4)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let header = encoded == 1 ? 16 : 8
            guard data.count - position >= header else { throw AudioEditError.unreadableAudio }
            let size = encoded == 0 ? UInt64(data.count - position) : encoded == 1
                ? data[(position + 8)..<(position + 16)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) } : encoded
            guard size >= header, size <= data.count - position else { throw AudioEditError.unreadableAudio }
            let next = position + Int(size)
            result.append(Box(type: Data(data[(position + 4)..<(position + 8)]), payload: Data(data[(position + header)..<next])))
            position = next
        }
        return result
    }
}
