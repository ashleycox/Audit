import AppKit
import Testing
@testable import AUdit

struct SpeechGeneratorFileTests {
    private func read(_ data: Data, extension suffix: String) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension(suffix)
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        return try await SpeechTextFile.read(url)
    }

    @Test func unicodePlainTextPreservesPunctuationAndLines() async throws {
        let source = "[Café], こんにちは!\nSecond line."
        // Use UTF-16 so the text reader has to detect an encoding other than UTF-8 while preserving
        // punctuation, non-Latin characters, and line breaks.
        let data = try #require(source.data(using: .utf16))
        #expect(try await read(data, extension: "txt") == source)
    }

    @Test(arguments: ["rtf", "doc", "docx"])
    func richDocumentsImportAsEditableText(suffix: String) async throws {
        let type: NSAttributedString.DocumentType = switch suffix {
        case "doc": .docFormat
        case "docx": .officeOpenXML
        default: .rtf
        }
        let source = NSAttributedString(string: "Crème brûlée.\nSecond [paragraph].")
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: type])
        let result = try await read(data, extension: suffix.uppercased())
        #expect(result.trimmingCharacters(in: .newlines) == source.string)
    }

    @Test func htmlImportsOnlyReadableTextAndKeepsParagraphsSeparate() async throws {
        let source = """
        <!doctype html><html><head><title>Page title</title></head><body>
        <h1>Café</h1><script>window.fake = true</script>
        <p>Two &amp; <strong>three.</strong></p><p style="display:none">Hidden</p>
        </body></html>
        """
        let result = try await read(Data(source.utf8), extension: "html")
        #expect(result.split(whereSeparator: \.isWhitespace).map(String.init) == ["Café", "Two", "&", "three."])
    }

    @Test func markdownKeepsParagraphsAndOmitsFormattingAndLinkTargets() async throws {
        let source = "# Instructions\n\nA **bold** [word](https://example.org).\n\n- One\n- Two"
        let result = try await read(Data(source.utf8), extension: "md")
        #expect(result == "Instructions\nA bold word.\nOne\nTwo")
    }

    @Test func emptyFileReportsAnError() async {
        await #expect(throws: ToolFailure.self) { try await read(Data("\r\n ".utf8), extension: "txt") }
    }
}
