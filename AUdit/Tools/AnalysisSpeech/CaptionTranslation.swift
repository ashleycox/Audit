import Foundation
import Translation

enum CaptionTranslation {
    static func language(_ identifier: String) -> Locale.Language {
        let language = Locale.Language(identifier: identifier)
        guard let code = language.languageCode?.identifier else { return language }
        // Preserve the writing system when resolving a language for translation. Region variants
        // need not create separate translation languages here.
        return Locale.Language(identifier: [code, language.script?.identifier].compactMap { $0 }.joined(separator: "-"))
    }

    /// A response stays attached to the original caption ID even when another caption has the same text.
    static func translate(_ rows: [AudioLandmark], using session: TranslationSession) async throws -> [UUID: String] {
        var result: [UUID: String] = [:]
        for row in rows where row.kind == .transcript {
            try Task.checkCancellation()
            result[row.id] = try await session.translate(row.text).targetText
        }
        return result
    }
}
