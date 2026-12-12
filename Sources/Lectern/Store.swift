import Foundation
import LecternCore

// MARK: - library.json: this Mac only

/// A book on this Mac's shelf. Its id is the SHA-256 of the file, shared with progress.json.
nonisolated struct LibraryItem: Codable, Identifiable, Hashable {
    var id: String
    var bookmark: Data?
    var path: String
    var format: BookFormat
    var title: String
    var authors: [String]
    var language: String
    var addedAt: Date
    var fileModified: Date?
    var sentenceCounts: [Int]
    /// Characters per chapter, for progress and time estimates.
    var chapterLengths: [Int]
    var coverFile: String?
    /// The accent taken from the cover, as "#RRGGBB".
    var tint: String?
    var folderID: UUID?

    var authorLine: String { authors.formatted(.list(type: .and)) }
}

nonisolated struct WatchedFolder: Codable, Identifiable, Hashable {
    var id: UUID
    var bookmark: Data?
    var path: String
    var lastScanned: Date?

    var name: String { FileManager.default.displayName(atPath: path) }
}

nonisolated struct LibraryFile: Codable {
    var schemaVersion = 1
    var books: [LibraryItem] = []
    var folders: [WatchedFolder] = []
}

// MARK: - progress.json: what another device would sync

nonisolated struct ProgressFile: Codable {
    var schemaVersion = 1
    /// Keyed by book id (SHA-256 of the file).
    var books: [String: BookProgress] = [:]
}

nonisolated struct BookProgress: Codable, Hashable {
    /// Title and authors are copied here so the file makes sense without library.json.
    var title: String
    var authors: [String]
    /// The sentence to resume from.
    var chapter: Int
    var sentence: Int
    var finished: Bool
    var updatedAt: Date
    var bookmarks: [Bookmark]
}

nonisolated struct Bookmark: Codable, Identifiable, Hashable {
    var id: UUID
    var chapter: Int
    var sentence: Int
    var note: String
    /// The start of the sentence, shown in the list.
    var excerpt: String
    var createdAt: Date
    var updatedAt: Date
}

// MARK: - Files

nonisolated enum Storage {
    static let support = URL.applicationSupportDirectory.appending(path: "Lectern", directoryHint: .isDirectory)
    static let caches = URL.cachesDirectory.appending(path: "Lectern", directoryHint: .isDirectory)
    static let libraryURL = support.appending(path: "library.json")
    static let progressURL = support.appending(path: "progress.json")

    static func cacheDirectory(for id: String) -> URL {
        caches.appending(path: id, directoryHint: .isDirectory)
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            NSLog("Lectern: couldn't save \(url.lastPathComponent): \(error)")
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
