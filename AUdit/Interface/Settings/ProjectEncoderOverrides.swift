import Foundation

/// Application profiles remain full EncoderSettings records. A project's
/// explicit fields live under a different key so UserDefaults can still
/// resolve the latest parent profile every time an export is prepared.
struct ProjectEncoderOverrides: Codable, Sendable {
    private(set) var fields: Set<String>
    private var values: EncoderSettings

    static func key(_ format: AudioEncoding) -> String { "project.encoder." + format.rawValue }

    init(format: AudioEncoding) {
        fields = []
        values = EncoderSettings(encoding: format)
    }

    static func read(_ format: AudioEncoding, in defaults: UserDefaults) -> Self? {
        decode(defaults.data(forKey: key(format)), format: format)
    }

    static func decode(_ data: Data?, format: AudioEncoding) -> Self? {
        guard let data, let item = try? JSONDecoder().decode(Self.self, from: data),
              item.values.encoding == format, (try? item.values.validate()) != nil,
              item.fields.isSubset(of: EncoderOption.supported(by: format).map(\.id)) else { return nil }
        return item
    }

    func applying(to parent: EncoderSettings) -> EncoderSettings {
        var result = parent
        for option in EncoderOption.supported(by: parent.encoding) where fields.contains(option.id) {
            option.copy(values, &result)
        }
        return result
    }

    mutating func pin(_ option: EncoderOption, from settings: EncoderSettings) {
        fields.insert(option.id)
        option.copy(settings, &values)
    }

    mutating func inherit(_ option: EncoderOption) {
        fields.remove(option.id)
        option.reset(&values)
    }

    /// Existing projects deliberately froze the whole profile. Preserve every
    /// field in that case, even a value that currently matches the parent.
    mutating func record(_ updated: EncoderSettings, against previous: EncoderSettings?) {
        for option in EncoderOption.supported(by: updated.encoding) {
            if let previous, !option.differs(previous, updated) { continue }
            pin(option, from: updated)
        }
    }

    func write(to dictionary: inout [String: Any]) {
        dictionary[Self.key(values.encoding)] = fields.isEmpty ? nil : try? JSONEncoder().encode(self)
    }
}

extension ProjectEncoderOverrides {
    /// A reset is reversible at field granularity. Restore a previous pin
    /// even if its value matched the parent at the time of the reset.
    mutating func restore(_ option: EncoderOption, from previous: Self?) {
        if let previous, previous.fields.contains(option.id) {
            pin(option, from: previous.values)
        } else {
            inherit(option)
        }
    }
}
