import Foundation

extension BatchSplit {
    struct Naming: Codable, Equatable, Sendable {
        var folderSuffix = "Parts"
        var piecePrefix = "Part"

        var normalized: Self {
            Self(folderSuffix: folderSuffix.trimmingCharacters(in: .whitespacesAndNewlines),
                 piecePrefix: piecePrefix.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var isValid: Bool {
            let names = normalized
            return Self.isValidComponent(names.folderSuffix) && Self.isValidComponent(names.piecePrefix)
                && !names.piecePrefix.hasPrefix(".")
        }

        func validate() throws {
            guard isValid else {
                throw ToolFailure.problem("Enter a folder suffix and piece prefix up to 100 UTF-8 bytes each. Avoid slashes, colons and control characters. Start the piece prefix with a character other than a period.")
            }
        }

        // Validate user-entered names as single path components before allowing the split to use
        // them below the destination directory.
        private static func isValidComponent(_ component: String) -> Bool {
            !component.isEmpty && component.utf8.count <= 100 && !component.contains("/") && !component.contains(":")
                && !component.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
    }
}
