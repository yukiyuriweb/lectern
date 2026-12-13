import Foundation

/// A book reduced to what is read aloud: chapters of blocks of sentences.
///
/// A reading position is (chapter index, sentence index within the chapter), so the cleanup and
/// sentence splitting that produce this structure must give the same result on every platform
/// that reads `progress.json`. The rules are in docs/text-processing.md and pinned by the
/// fixtures in Fixtures/text-processing.
public struct BookContent: Codable, Sendable, Equatable {
    public var title: String
    public var authors: [String]
    /// The primary language subtag, "ja" or "en" (or whatever an EPUB declares).
    public var language: String
    public var chapters: [Chapter]

    public init(title: String, authors: [String], language: String, chapters: [Chapter]) {
        self.title = title
        self.authors = authors
        self.language = language
        self.chapters = chapters
    }
}

public struct Chapter: Codable, Sendable, Equatable {
    public var title: String?
    public var blocks: [Block]
    /// For an EPUB, the document in the archive the chapter was read from, which reading mode shows.
    public var source: String?

    public init(title: String?, blocks: [Block], source: String? = nil) {
        self.title = title
        self.blocks = blocks
        self.source = source
    }

    /// Every sentence of the chapter in reading order; a position's sentence index points into this.
    public var sentences: [String] { blocks.flatMap(\.sentences) }

    public var sentenceCount: Int { blocks.reduce(0) { $0 + $1.sentences.count } }

    public var characterCount: Int { blocks.reduce(0) { $0 + $1.sentences.reduce(0) { $0 + $1.count } } }
}

public struct Block: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case heading, paragraph
        /// Code and tables are not read; they stay as empty blocks so the reader can mark the gap.
        case code, table
    }

    public var kind: Kind
    public var sentences: [String]

    public init(kind: Kind, sentences: [String]) {
        self.kind = kind
        self.sentences = sentences
    }
}

/// The result of parsing a file: its text, and the cover image an EPUB carries.
public struct ParsedBook: Sendable {
    public var content: BookContent
    public var cover: Data?
    /// The cover's file extension, e.g. "jpg".
    public var coverExtension: String?
}

public enum BookFormat: String, Codable, Sendable, CaseIterable {
    case epub, markdown, text

    public init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "epub": self = .epub
        case "md", "markdown": self = .markdown
        case "txt", "text": self = .text
        default: return nil
        }
    }

    public static let fileExtensions = ["epub", "md", "markdown", "txt", "text"]
}
