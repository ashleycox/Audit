import AppKit
import UniformTypeIdentifiers
import WebKit

enum SpeechTextFile {
    static let allowedContentTypes: [UTType] = [.plainText, .rtf, .html] +
        ["md", "markdown", "doc", "docx"].compactMap { UTType(filenameExtension: $0) }

    @concurrent static func read(_ url: URL) async throws -> String {
        try Task.checkCancellation()
        // Keep the selected file accessible across any awaited import work and release the scope
        // when text extraction finishes.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let text: String
        switch url.pathExtension.lowercased() {
        case "doc": text = try richText(url, type: .docFormat)
        case "docx": text = try richText(url, type: .officeOpenXML)
        case "rtf": text = try richText(url, type: .rtf)
        case "htm", "html", "xhtml":
            // Import local text without letting linked pictures, frames or stylesheets
            // fetch content while WebKit extracts the document's readable text.
            let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">"#
            let html = try policy + plainText(url)
            text = try await NSAttributedString.fromHTML(html, options: [:]).0.string
        case "md", "markdown", "mdown", "mkd":
            let markdown = try AttributedString(markdown: plainText(url))
            // Foundation removes block separators from the character view. Retain a
            // pause between headings, paragraphs, list items and table cells.
            var content = ""
            var previousBlock: Int?
            for run in markdown.runs {
                try Task.checkCancellation()
                let block = run.presentationIntent?.components.first?.identity
                if block != previousBlock && !content.isEmpty { content.append("\n") }
                content.append(contentsOf: markdown[run.range].characters)
                previousBlock = block
            }
            text = content
        default:
            text = try plainText(url)
        }
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolFailure.problem("The file contains no text to speak.")
        }
        return text
    }

    private static func plainText(_ url: URL) throws -> String {
        var encoding = String.Encoding.utf8
        return try String(contentsOf: url, usedEncoding: &encoding)
    }

    private static func richText(_ url: URL, type: NSAttributedString.DocumentType) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil)
            .string.replacingOccurrences(of: "\u{fffc}", with: " ")
    }
}
