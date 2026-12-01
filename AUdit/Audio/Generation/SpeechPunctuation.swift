import Foundation

enum SpeechPunctuationMode: String, CaseIterable, Codable, Sendable {
    case none, some, all

    var title: String {
        switch self {
        case .none: "Speak none"
        case .some: "Speak some"
        case .all: "Speak all"
        }
    }
}

struct SpeechPunctuationRule: Identifiable, Codable, Equatable, Sendable {
    var punctuation: String
    var speakAs: String
    var id: String { punctuation }

    static let startingList = [
        Self(punctuation: ",", speakAs: "comma"),
        Self(punctuation: ".", speakAs: "full stop"),
        Self(punctuation: "[", speakAs: "left bracket")
    ]

    var accessiblePunctuation: String {
        punctuation.map { SpeechPunctuation.punctuationName($0) ?? String($0) }.joined(separator: " ")
    }

    var validationError: String? {
        guard !punctuation.isEmpty, punctuation.count <= 16, punctuation.allSatisfy({ character in
            guard let scalar = character.unicodeScalars.first else { return false }
            return CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar)
        }) else { return "Enter one to sixteen punctuation marks or symbols." }
        guard !speakAs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Enter the words to speak for this punctuation."
        }
        return nil
    }
}

enum SpeechPunctuation {
    static func apply(_ mode: SpeechPunctuationMode, rules: [SpeechPunctuationRule], to source: String,
                      keepingPhrasing: Bool = false) throws -> String {
        try Task.checkCancellation()
        guard mode != .none else { return source }
        // Longest match wins, so a rule for "..." can coexist with one for ".".
        let groupedRules = mode == .some ? Dictionary(grouping: rules.filter { $0.validationError == nil }
            .sorted { $0.punctuation.count > $1.punctuation.count }, by: { $0.punctuation.first }) : [:]
        var result = ""
        var index = source.startIndex
        var names = ""
        var endsSentence = false
        func finishNames(before next: Character? = nil) {
            guard !names.isEmpty else { return }
            // A lowercase label can make a voice interpret a preceding full stop as an
            // abbreviation. A paragraph break keeps the preceding sentence's cadence.
            if endsSentence { result.append("\n\n") }
            else if result.last?.isWhitespace == false { result.append(" ") }
            result.append(names)
            names.removeAll(keepingCapacity: true)
            endsSentence = false
            if let next, !next.isWhitespace { result.append(" ") }
        }
        var matchesUntilCheck = 2_048
        while index < source.endIndex {
            matchesUntilCheck -= 1
            if matchesUntilCheck == 0 {
                try Task.checkCancellation()
                matchesUntilCheck = 2_048
            }
            let character = source[index]
            var next = source.index(after: index)
            var name: String?
            if mode == .all {
                name = punctuationName(character)
            } else if let rule = groupedRules[character]?.first(where: { source[index...].hasPrefix($0.punctuation) }) {
                name = rule.speakAs
                next = source.index(index, offsetBy: rule.punctuation.count)
            }
            if let name {
                // The original word receives the inflection. Keep a cluster such as “?!”
                // together, then speak its labels once, in the order the author typed them.
                if keepingPhrasing && !isNumericSeparator(in: source, range: index..<next) {
                    for mark in source[index..<next] where isPhraseBoundary(mark) || (endsSentence && isClosingMark(mark)) {
                        result.append(mark)
                        endsSentence = endsSentence || isSentenceEnding(mark)
                    }
                }
                if names.last?.isWhitespace == false { names.append(" ") }
                names.append(name)
            } else if keepingPhrasing && !names.isEmpty && (isPhraseBoundary(character) || isClosingMark(character)) {
                result.append(character)
                endsSentence = endsSentence || isSentenceEnding(character)
            } else {
                finishNames(before: character)
                result.append(character)
                endsSentence = keepingPhrasing && (isSentenceEnding(character) || (endsSentence && isClosingMark(character)))
            }
            index = next
        }
        finishNames()
        return result
    }

    // A mark between digits can be part of a number. The main scan uses this check before treating
    // a decimal or grouping separator as a clause boundary.
    private static func isNumericSeparator(in source: String, range: Range<String.Index>) -> Bool {
        guard range.lowerBound > source.startIndex, range.upperBound < source.endIndex,
              source[range.lowerBound] == "." || source[range.lowerBound] == ",",
              source.index(after: range.lowerBound) == range.upperBound else { return false }
        return source[source.index(before: range.lowerBound)].isNumber && source[range.upperBound].isNumber
    }

    private static func isPhraseBoundary(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        // Currency signs and other symbols may be pronounced by the voice itself.
        // Restore only marks that delimit clauses or sentences to avoid reading a symbol twice.
        return scalar.properties.isTerminalPunctuation || scalar.properties.generalCategory == .closePunctuation ||
            "…‥–—―".unicodeScalars.contains(scalar)
    }

    private static func isSentenceEnding(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.properties.isSentenceTerminal || scalar == "…"
    }

    private static func isClosingMark(_ character: Character) -> Bool {
        switch character.unicodeScalars.first?.properties.generalCategory {
        case .closePunctuation, .finalPunctuation: true
        default: character == "\"" || character == "'"
        }
    }

    /// Use familiar spoken names for common marks and Unicode names for other scripts.
    static func punctuationName(_ character: Character) -> String? {
        if let name = commonNames[character] { return name }
        guard let scalar = character.unicodeScalars.first,
              CharacterSet.punctuationCharacters.contains(scalar) || scalar.properties.generalCategory == .mathSymbol ||
                scalar.properties.generalCategory == .currencySymbol,
              character.unicodeScalars.dropFirst().allSatisfy({ $0.properties.isVariationSelector }) else { return nil }
        if let name = commonNames[Character(String(scalar))] { return name }
        return scalar.properties.name?.lowercased().replacingOccurrences(of: "-", with: " ")
    }

    private static let commonNames: [Character: String] = [
        "!": "exclamation mark", "\"": "double quote", "#": "hash", "$": "dollar sign",
        "%": "percent", "&": "ampersand", "'": "apostrophe", "(": "left parenthesis",
        ")": "right parenthesis", "*": "asterisk", "+": "plus", ",": "comma", "-": "hyphen",
        ".": "full stop", "/": "slash", ":": "colon", ";": "semicolon", "<": "less than",
        "=": "equals", ">": "greater than", "?": "question mark", "@": "at sign",
        "[": "left bracket", "\\": "backslash", "]": "right bracket", "^": "caret",
        "_": "underscore", "`": "backtick", "{": "left brace", "|": "vertical bar",
        "}": "right brace", "~": "tilde", "…": "ellipsis", "–": "en dash", "—": "em dash",
        "‘": "left single quote", "’": "right single quote", "“": "left double quote",
        "”": "right double quote"
    ]
}
