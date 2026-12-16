import Foundation

struct DeliverySpecification: Codable, Equatable, Sendable {
    var sampleRate: Int?
    var channels: Int?
    var loudnessTarget: Double?
    var loudnessTolerance = 1.0
    var maximumTruePeak: Double?

    var hasTarget: Bool {
        sampleRate != nil || channels != nil || loudnessTarget != nil || maximumTruePeak != nil
    }

    var isValid: Bool {
        (sampleRate.map { (1...768_000).contains($0) } ?? true)
            && (channels.map { (1...Int(UInt16.max)).contains($0) } ?? true)
            && (loudnessTarget.map { (-70...0).contains($0) } ?? true)
            && (0...20).contains(loudnessTolerance)
            && (maximumTruePeak.map { (-70...12).contains($0) } ?? true)
    }

    static func saved(for format: AudioEncoding, in defaults: UserDefaults) -> Self {
        // Treat absent, obsolete or invalid values as a default specification so old preferences
        // cannot block verification.
        decode(defaults.data(forKey: key(format))) ?? .init()
    }

    /// Version the stored requirements independently of the export job.
    /// Unversioned records were written by earlier versions of Export Multiple.
    private struct Record: Codable {
        var version = 1
        let requirements: DeliverySpecification
    }

    static func decode(_ data: Data?) -> Self? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        if let record = try? decoder.decode(Record.self, from: data) {
            return record.version == 1 && record.requirements.isValid ? record.requirements : nil
        }
        guard let value = try? decoder.decode(Self.self, from: data), value.isValid else { return nil }
        return value
    }

    var summary: String {
        var terms: [String] = []
        if let sampleRate { terms.append(sampleRate.formatted() + " Hz") }
        if let channels { terms.append(channels == 1 ? "1 channel" : channels.formatted() + " channels") }
        if let loudnessTarget {
            terms.append(loudnessTarget.formatted() + " LUFS ± " + loudnessTolerance.formatted() + " LU")
        }
        if let maximumTruePeak { terms.append("Maximum " + maximumTruePeak.formatted() + " dBTP") }
        return terms.isEmpty ? "No additional requirements" : terms.joined(separator: " · ")
    }

    func save(for format: AudioEncoding, in defaults: UserDefaults) {
        guard isValid, let data = try? JSONEncoder().encode(Record(requirements: self)) else { return }
        defaults.set(data, forKey: Self.key(format))
    }

    static func key(_ format: AudioEncoding) -> String { "export.deliverySpecification." + format.rawValue }
}
