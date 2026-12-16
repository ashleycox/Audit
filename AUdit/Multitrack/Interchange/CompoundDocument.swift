import Foundation

/// AAF's structured storage uses little-endian CFB streams. Keep offsets
/// checked before loading integers, including table entries in untrusted files.
extension Data {
    static func little<T: FixedWidthInteger>(_ value: T) -> Data {
        Swift.withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    func integer<T: FixedWidthInteger>(_ offset: Int, as type: T.Type) throws -> T {
        guard offset >= 0, offset <= count - MemoryLayout<T>.size else { throw CompoundDocument.invalid }
        return withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: type)) }
    }

    mutating func put<T: FixedWidthInteger>(_ value: T, at offset: Int) {
        replaceSubrange(offset..<(offset + MemoryLayout<T>.size), with: Self.little(value))
    }
}

struct CompoundDocument: Codable {
    var name: String
    var classID = Data(repeating: 0, count: 16)
    var children: [Self]?
    var data: Data?

    static let invalid = TimelineFailure.invalid("This AAF has an invalid or unsupported storage structure.")
    private static let magic = Data([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1])
    private static let end = UInt32.max - 1

    /// Produce a version 4 document. Allocate short streams in 64-byte mini
    /// sectors and store their combined stream as a normal root extent.
    func encoded() throws -> Data {
        let size = 4096
        var sectors = Data(), fat = [UInt32](), mini = Data(), miniFAT = [UInt32]()
        func append(_ bytes: Data, size: Int, to target: inout Data, table: inout [UInt32]) -> UInt32 {
            guard !bytes.isEmpty else { return Self.end }
            let start = UInt32(table.count)
            let count = (bytes.count + size - 1) / size
            for _ in 0..<count { table.append(UInt32(table.count + 1)) }
            table[table.count - 1] = Self.end
            target.append(bytes)
            target.append(Data(repeating: 0, count: count * size - bytes.count))
            return start
        }
        var directory = [Data]()
        func add(_ node: Self, root: Bool = false, red: Bool = false) throws -> UInt32 {
            let id = UInt32(directory.count)
            directory.append(Data())
            var record = Data(repeating: 0, count: 128)
            let label = Data((node.name + "\0").utf16.flatMap { Data.little($0) })
            guard label.count <= 64, node.classID.count == 16 else { throw Self.invalid }
            record.replaceSubrange(0..<label.count, with: label)
            record.put(UInt16(label.count), at: 64)
            record[66] = root ? 5 : (node.data == nil ? 1 : 2)
            record[67] = red ? 0 : 1
            for offset in [68, 72, 76] { record.put(UInt32.max, at: offset) }
            record.replaceSubrange(80..<96, with: node.classID)
            if let stream = node.data {
                let first = stream.count < size
                    ? append(stream, size: 64, to: &mini, table: &miniFAT)
                    : append(stream, size: size, to: &sectors, table: &fat)
                record.put(first, at: 116)
                record.put(UInt64(stream.count), at: 120)
            } else {
                // CFB directory ordering is by UTF-16 length, then uppercase
                // code units. Colour only the partial bottom level red.
                let sorted = (node.children ?? []).sorted {
                    if $0.name.utf16.count != $1.name.utf16.count { return $0.name.utf16.count < $1.name.utf16.count }
                    return $0.name.uppercased().utf16.lexicographicallyPrecedes($1.name.uppercased().utf16)
                }
                let depth = Int.bitWidth - sorted.count.leadingZeroBitCount - 1
                func branch(_ range: Range<Int>, level: Int) throws -> UInt32 {
                    guard !range.isEmpty else { return UInt32.max }
                    let mid = range.lowerBound + range.count / 2
                    let entry = try add(sorted[mid], red: level == depth && level > 0)
                    let left = try branch(range.lowerBound..<mid, level: level + 1)
                    let right = try branch((mid + 1)..<range.upperBound, level: level + 1)
                    directory[Int(entry)].put(left, at: 68)
                    directory[Int(entry)].put(right, at: 72)
                    return entry
                }
                record.put(try branch(sorted.indices, level: 0), at: 76)
            }
            directory[Int(id)] = record
            return id
        }
        _ = try add(self, root: true)
        let firstMini = append(mini, size: size, to: &sectors, table: &fat)
        directory[0].put(firstMini, at: 116)
        directory[0].put(UInt64(mini.count), at: 120)
        let miniCount = (miniFAT.count + 1023) / 1024
        miniFAT += Array(repeating: .max, count: miniCount * 1024 - miniFAT.count)
        let miniStart = append(miniFAT.withUnsafeBytes { Data($0) }, size: size, to: &sectors, table: &fat)
        let dirStart = append(directory.reduce(into: Data()) { $0.append($1) }, size: size, to: &sectors, table: &fat)
        let fatCount = (fat.count + 1022) / 1023
        guard fatCount <= 109 else { throw TimelineFailure.invalid("The AAF index is too large. Export fewer tracks at once.") }
        var header = Data(repeating: 0, count: size)
        header.replaceSubrange(0..<8, with: Self.magic)
        header.replaceSubrange(8..<24, with: [1,2,1,13,0,2,0,0,6,14,43,52,3,2,1,1])
        for (i, word) in [62, 4, 0xfffe, 12, 6].enumerated() { header.put(UInt16(word), at: 24 + i * 2) }
        header.put(UInt32((directory.count + 31) / 32), at: 40)
        header.put(UInt32(fatCount), at: 44)
        header.put(dirStart, at: 48)
        header.put(UInt32(size), at: 56)
        header.put(miniStart, at: 60)
        header.put(UInt32(miniCount), at: 64)
        header.put(Self.end, at: 68)
        for i in 0..<109 { header.put(i < fatCount ? UInt32(fat.count + i) : .max, at: 76 + i * 4) }
        fat += Array(repeating: UInt32.max - 2, count: fatCount)
        fat += Array(repeating: .max, count: fatCount * 1024 - fat.count)
        return header + sectors + fat.withUnsafeBytes { Data($0) }
    }

    static func decode(_ file: Data) throws -> Self {
        guard file.starts(with: magic), try file.integer(28, as: UInt16.self) == 0xfffe,
              try file.integer(32, as: UInt16.self) == 6 else { throw invalid }
        let shift = try file.integer(30, as: UInt16.self)
        guard shift == 9 || shift == 12 else { throw invalid }
        let size = 1 << Int(shift)
        func index(_ bytes: Data, _ offset: Int) throws -> Int { Int(try bytes.integer(offset, as: UInt32.self)) }
        func sector(_ i: Int) throws -> Data {
            guard i >= 0, i < file.count / size - 1 else { throw invalid }
            return file.subdata(in: (i + 1) * size..<(i + 2) * size)
        }
        var ids = try (0..<109).map { try index(file, 76 + $0 * 4) }
        var next = try index(file, 68)
        let extra = try index(file, 72)
        guard extra <= file.count / size else { throw invalid }
        // Some AAF writers mark an empty DIFAT as FREESECT instead of
        // ENDOFCHAIN. The sector count determines whether there is anything
        // to traverse. Never interpret either sentinel as a sector number.
        var seen = Set<Int>()
        for _ in 0..<extra {
            guard seen.insert(next).inserted else { throw invalid }
            let data = try sector(next)
            for i in stride(from: 0, to: size - 4, by: 4) { ids.append(try index(data, i)) }
            next = try index(data, size - 4)
        }
        guard next == Int(end) || (extra == 0 && next == Int(UInt32.max)) else { throw invalid }
        let count = try index(file, 44)
        guard count <= ids.count, count <= file.count / size else { throw invalid }
        var fat = Data()
        for id in ids.prefix(count) { fat.append(try sector(id)) }
        var mini = Data(), miniTable = Data()
        var remaining = file.count * 3
        func read(_ first: Int, length: Int? = nil, small: Bool = false) throws -> Data {
            var current = first, contents = Data(), chain = Set<Int>()
            while current != Int(end), length.map({ contents.count < $0 }) ?? true {
                let width = small ? 64 : size
                remaining -= width
                guard remaining >= 0, chain.insert(current).inserted else { throw invalid }
                if small {
                    guard current < mini.count / width else { throw invalid }
                    contents.append(mini.subdata(in: current * width..<(current + 1) * width))
                } else { contents.append(try sector(current)) }
                current = try index(small ? miniTable : fat, current * 4)
            }
            guard let length else { return contents }
            guard length <= contents.count else { throw invalid }
            return contents.prefix(length)
        }
        let directory = try read(index(file, 48))
        miniTable = try read(index(file, 60), length: index(file, 64) * size)
        func length(_ offset: Int) throws -> Int {
            let n = try directory.integer(offset + 120, as: UInt64.self)
            guard n <= UInt64(file.count) else { throw invalid }
            return Int(n)
        }
        mini = try read(index(directory, 116), length: length(0))
        var visited = Set<Int>()
        func entries(_ id: Int, depth: Int) throws -> [Self] {
            if id == Int(UInt32.max) { return [] }
            guard depth <= 128, id < directory.count / 128, visited.insert(id).inserted else { throw invalid }
            let offset = id * 128
            let bytes = Int(try directory.integer(offset + 64, as: UInt16.self))
            guard (2...64).contains(bytes), bytes.isMultiple(of: 2),
                  let name = String(data: directory.subdata(in: offset..<(offset + bytes - 2)), encoding: .utf16LittleEndian) else { throw invalid }
            var node = Self(name: name, classID: directory.subdata(in: (offset + 80)..<(offset + 96)))
            switch directory[offset + 66] {
            case 1, 5:
                node.children = try entries(index(directory, offset + 76), depth: depth + 1)
            case 2:
                let n = try length(offset)
                node.data = try read(index(directory, offset + 116), length: n, small: n < 4096)
            default: throw invalid
            }
            let left = try entries(index(directory, offset + 68), depth: depth + 1)
            let right = try entries(index(directory, offset + 72), depth: depth + 1)
            return left + [node] + right
        }
        guard let root = try entries(0, depth: 0).first else { throw invalid }
        return root
    }
}
