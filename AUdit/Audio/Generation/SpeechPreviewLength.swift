import Foundation

enum SpeechPreviewLength {
    static let key = "generator.speech.previewLength"
    static let standard = 240

    static func value(in defaults: UserDefaults) -> Int {
        // Preferences bridge booleans and numbers through NSNumber. Check the Core Foundation type
        // and reject values that aren't positive integers.
        guard let number = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let value = Int(number.stringValue), value > 0 else { return standard }
        return value
    }

    static func parse(_ text: String, locale: Locale = .current) -> Int? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let format = IntegerFormatStyle<Int>.number.locale(locale)
        guard let count = try? Int(input, format: format, lenient: false), count > 0 else { return nil }
        // The integer parser can accept just a numeric prefix, including the part before a decimal point.
        guard input.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) ||
                input == count.formatted(format) else { return nil }
        return count
    }
}
