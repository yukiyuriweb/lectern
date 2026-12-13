import CryptoKit
import Foundation

public enum BookParser {
    public enum ParseError: LocalizedError {
        case unsupported, unreadableText, empty

        public var errorDescription: String? {
            switch self {
            case .unsupported: String(localized: "Lectern reads EPUB, Markdown and plain text files.")
            case .unreadableText: String(localized: "The file's text encoding isn't supported.")
            case .empty: String(localized: "The file has no text to read.")
            }
        }
    }

    /// A book's identity: the SHA-256 of the file, so the same book matches on every device.
    public static func identifier(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func parse(data: Data, filename: String) throws -> ParsedBook {
        let ext = (filename as NSString).pathExtension
        let stem = ((filename as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let format = BookFormat(fileExtension: ext) else { throw ParseError.unsupported }

        var book: ParsedBook
        switch format {
        case .epub:
            book = try EPUBParser.parse(data: data, fallbackTitle: stem)
        case .markdown:
            guard let text = decode(data) else { throw ParseError.unreadableText }
            var result = MarkdownParser.parse(text)
            // Each chapter's page in reading mode.
            if let pages = MarkdownPages.pagePaths(text, chapterCount: result.chapters.count) {
                for i in result.chapters.indices { result.chapters[i].source = pages[i] }
            }
            book = ParsedBook(content: BookContent(title: result.title ?? stem, authors: result.authors,
                                                   language: TextRules.detectLanguage(result.chapters), chapters: result.chapters))
        case .text:
            guard let text = decode(data) else { throw ParseError.unreadableText }
            var result = PlainTextParser.parse(text)
            // Each chapter's page in reading mode, made from the parsed text.
            for i in result.chapters.indices { result.chapters[i].source = MarkdownPages.pagePath(i) }
            book = ParsedBook(content: BookContent(title: result.title ?? stem, authors: result.authors,
                                                   language: TextRules.detectLanguage(result.chapters), chapters: result.chapters))
        }
        guard book.content.chapters.contains(where: { $0.sentenceCount > 0 }) else { throw ParseError.empty }
        return book
    }

    /// UTF-8 (with or without a BOM), UTF-16 with a BOM, then the Japanese legacy encodings.
    public static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        for encoding in [String.Encoding.utf8, .shiftJIS, .japaneseEUC] {
            if var s = String(data: data, encoding: encoding) {
                if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
                return s
            }
        }
        return String(data: data, encoding: .isoLatin1)
    }
}

extension ParsedBook {
    init(content: BookContent) {
        self.init(content: content, cover: nil, coverExtension: nil)
    }
}
