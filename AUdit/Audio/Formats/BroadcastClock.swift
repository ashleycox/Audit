import Foundation

/// The BWF time reference is the number of audio samples since midnight at
/// the file rate. Keep the integer intact, including for references above 2^53.
extension AudioClip.SourceFormat {
    var broadcastReference: UInt64? {
        guard let chunk = containerTags["bext"], chunk.count >= 346 else { return nil }
        return chunk.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 338, as: UInt64.self)) }
    }

    /// The five version 2 loudness fields describe the original programme.
    /// EBU Tech 3285 reserves 0x7fff for measurements that are unavailable.
    mutating func invalidateProgrammeLevels() {
        guard let chunk = containerTags["bext"], chunk.count >= 422,
              chunk[346] == 2, chunk[347] == 0 else { return }
        for offset in stride(from: 412, to: 422, by: 2) {
            containerTags["bext"]?.replaceSubrange(offset..<(offset + 2), with: [0xff, 0x7f])
        }
    }

    mutating func advanceClock(by frames: Int = 0, from rate: Double, to output: Double) {
        invalidateProgrammeLevels()
        guard frames > 0 || rate != output else { return }
        guard let reference = broadcastReference ?? xmlReference else { return }
        let (offset, overflow) = reference.addingReportingOverflow(UInt64(frames))
        guard !overflow, let scaled = Self.scale(offset, from: rate, to: output) else {
            // Never wrap a damaged reference to the beginning of the day.
            clockOverflow = true
            return
        }
        setReference(scaled)
    }

    private static func scale(_ value: UInt64, from rate: Double, to output: Double) -> UInt64? {
        if rate == output { return value }
        guard let divisor = UInt64(exactly: rate), let multiplier = UInt64(exactly: output), divisor != 0 else {
            return UInt64(exactly: (Double(value) * output / rate).rounded())
        }
        let product = value.multipliedFullWidth(by: multiplier)
        guard product.high < divisor else { return nil }
        let (whole, remainder) = divisor.dividingFullWidth(product)
        if remainder < divisor - remainder { return whole }
        return whole == .max ? nil : whole + 1
    }

    private mutating func setReference(_ value: UInt64) {
        if broadcastReference != nil {
            withUnsafeBytes(of: value.littleEndian) {
                containerTags["bext"]?.replaceSubrange(338..<346, with: $0)
            }
        }
        if containerTags["iXML"] != nil { xmlReference = value }
    }

    /// Read the optional independent iXML timestamp once at file open. Edits
    /// only touch the integer. XML serialisation stays off the editing path.
    mutating func readXMLClock(rate: Double) {
        guard let bytes = containerTags["iXML"], let xml = String(data: bytes, encoding: .utf8) else { return }
        func number(_ field: String) -> UInt32? {
            guard let range = xml.range(of: "<" + field + ">"),
                  let end = xml[range.upperBound...].firstIndex(of: "<") else { return nil }
            return UInt32(xml[range.upperBound..<end].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let high = number("TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_HI"),
              let low = number("TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_LO") else { return }
        let originalRate = number("TIMESTAMP_SAMPLE_RATE").map(Double.init) ?? rate
        xmlReference = Self.scale(UInt64(high) << 32 | UInt64(low), from: originalRate, to: rate)
    }

    /// A new assembled master can have a new origin. Removing both timing
    /// chunks explicitly also removes their descriptive fields.
    mutating func prepareClock(_ settings: EncoderSettings, rate: Double) throws {
        if settings.broadcastMode == .omit {
            containerTags["bext"] = nil
            containerTags["iXML"] = nil
            xmlReference = nil
            clockOverflow = nil
            return
        }
        if settings.broadcastMode == .custom {
            if broadcastReference == nil { containerTags["bext"] = Data(repeating: 0, count: 602) }
            setReference(settings.broadcastStart ?? 0)
            clockOverflow = nil
        }
        if clockOverflow == true {
            throw AudioEditError.unsupportedEncoding("The Broadcast WAV clock exceeds its range. Choose a new origin or omit the timing chunks.")
        }
        guard let bytes = containerTags["iXML"], var xml = String(data: bytes, encoding: .utf8),
              let frequency = UInt64(exactly: rate) else { return }
        // Preserve vendor fields, whitespace outside the numeric fields and
        // any trailing NUL padding. Only replace existing timing elements.
        func replace(_ name: String, _ value: UInt64) {
            let pattern = "(?<=<" + name + ">)\\s*[0-9]+\\s*(?=</" + name + ">)"
            xml = xml.replacingOccurrences(of: pattern, with: String(value), options: .regularExpression)
        }
        replace("FILE_SAMPLE_RATE", frequency)
        if let stamp = broadcastReference ?? xmlReference {
            replace("TIMESTAMP_SAMPLE_RATE", frequency)
            for prefix in ["TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_", "BWF_TIME_REFERENCE_"] {
                replace(prefix + "HI", stamp >> 32)
                replace(prefix + "LO", stamp & 0xffff_ffff)
            }
        }
        containerTags["iXML"] = Data(xml.utf8)
    }
}
