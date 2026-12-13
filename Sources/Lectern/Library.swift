import Foundation
import LecternCore
import Observation

/// An error shown in an alert: what failed, and why.
struct AppError {
    var title: String
    var message: String
}

enum ReadingStatus {
    case unread, reading, finished
}

/// The shelf: books and watched folders (library.json) and reading progress (progress.json).
@Observable
final class Library {
    private(set) var books: [LibraryItem] = []
    private(set) var folders: [WatchedFolder] = []
    private(set) var progress: [String: BookProgress] = [:]
    /// Files waiting to be parsed.
    private(set) var pendingImports = 0
    /// An error to show in the main window.
    var error: AppError?

    init() {
        let file = Storage.load(LibraryFile.self, from: Storage.libraryURL) ?? LibraryFile()
        books = file.books
        folders = file.folders
        progress = Storage.load(ProgressFile.self, from: Storage.progressURL)?.books ?? [:]
    }

    func book(_ id: String?) -> LibraryItem? {
        guard let id else { return nil }
        return books.first { $0.id == id }
    }

    // MARK: - Adding

    /// Adds files, and folders as watched folders.
    func add(_ urls: [URL]) {
        var files: [URL] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                addFolder(url)
            } else if BookFormat(fileExtension: url.pathExtension) != nil {
                files.append(url)
            }
        }
        importFiles(files, folderID: nil)
    }

    func addFolder(_ url: URL) {
        if let existing = folders.first(where: { $0.path == url.path }) {
            rescan(existing)
            return
        }
        let folder = WatchedFolder(id: UUID(), bookmark: try? url.bookmarkData(), path: url.path, lastScanned: nil)
        folders.append(folder)
        saveLibrary()
        rescan(folder)
    }

    func rescanAll() {
        folders.forEach(rescan)
    }

    /// Imports new and changed files under a folder and drops books whose files are gone from it.
    func rescan(_ folder: WatchedFolder) {
        guard let url = Importer.resolve(folder) else { return }
        Task {
            let files = await Task.detached { Importer.files(in: url) }.value
            let found = Set(files.map(\.path))
            let gone = books.filter { $0.folderID == folder.id && !found.contains($0.path) && Importer.resolve($0) == nil }
            if !gone.isEmpty { remove(Set(gone.map(\.id))) }
            if let i = folders.firstIndex(where: { $0.id == folder.id }) {
                folders[i].path = url.path
                folders[i].lastScanned = .now
            }
            saveLibrary()
            importFiles(files, folderID: folder.id)
        }
    }

    private func importFiles(_ urls: [URL], folderID: UUID?) {
        guard !urls.isEmpty else { return }
        pendingImports += urls.count
        var known: [String: Importer.Known] = [:]
        for book in books { known[book.path] = .init(id: book.id, fileModified: book.fileModified) }
        let snapshot = known
        Task {
            var failures: [String] = []
            for url in urls {
                let result = await Task.detached { () -> Result<LibraryItem?, Error> in
                    Result { try Importer.importFile(at: url, folderID: folderID, known: snapshot) }
                }.value
                pendingImports -= 1
                switch result {
                case .success(let item?): insert(item)
                case .success(nil): break
                case .failure(let error): failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !failures.isEmpty {
                error = AppError(title: String(localized: "Some Files Couldn't Be Added"), message: failures.joined(separator: "\n"))
            }
        }
    }

    private func insert(_ item: LibraryItem) {
        if let i = books.firstIndex(where: { $0.id == item.id }) {
            // The same book again (e.g. a copy, or a file that came back): keep its place, follow the new file.
            books[i].path = item.path
            books[i].bookmark = item.bookmark
            books[i].fileModified = item.fileModified
            if books[i].folderID == nil { books[i].folderID = item.folderID }
        } else if let i = books.firstIndex(where: { $0.path == item.path }) {
            // The file was edited, so its id changed: carry the progress over when it still fits.
            let old = books[i]
            if var p = progress[old.id], progress[item.id] == nil {
                if p.chapter >= item.sentenceCounts.count { (p.chapter, p.sentence) = (0, 0) }
                p.bookmarks = p.bookmarks.filter { $0.chapter < item.sentenceCounts.count }
                progress[item.id] = p
                saveProgress()
            }
            var replacement = item
            replacement.addedAt = old.addedAt
            books[i] = replacement
            Importer.removeCache(id: old.id)
        } else {
            books.append(item)
        }
        saveLibrary()
    }

    // MARK: - Removing

    /// Removes books from the shelf. Their progress stays in progress.json, so adding the same file later resumes it.
    func remove(_ ids: Set<String>) {
        books.removeAll { ids.contains($0.id) }
        ids.forEach(Importer.removeCache)
        saveLibrary()
    }

    func removeFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        remove(Set(books.filter { $0.folderID == id }.map(\.id)))
    }

    // MARK: - Progress

    func status(_ item: LibraryItem) -> ReadingStatus {
        guard let p = progress[item.id] else { return .unread }
        if p.finished { return .finished }
        return p.chapter > 0 || p.sentence > 0 ? .reading : .unread
    }

    /// How far through the book, by characters.
    func fraction(_ item: LibraryItem) -> Double {
        guard let p = progress[item.id] else { return 0 }
        if p.finished { return 1 }
        let total = item.chapterLengths.reduce(0, +)
        guard total > 0 else { return 0 }
        return Double(charactersBefore(item, chapter: p.chapter, sentence: p.sentence)) / Double(total)
    }

    /// Estimated listening time left at the given speed.
    func remainingTime(_ item: LibraryItem, speed: Double) -> TimeInterval {
        let total = item.chapterLengths.reduce(0, +)
        let done = progress[item.id].map { $0.finished ? total : charactersBefore(item, chapter: $0.chapter, sentence: $0.sentence) } ?? 0
        return Double(total - done) / (SpeechRate.charactersPerSecond(language: item.language) * SpeechRate.effective(speed))
    }

    private func charactersBefore(_ item: LibraryItem, chapter: Int, sentence: Int) -> Int {
        let chapter = min(chapter, item.chapterLengths.count)
        var count = item.chapterLengths.prefix(chapter).reduce(0, +)
        if chapter < item.chapterLengths.count, chapter < item.sentenceCounts.count, item.sentenceCounts[chapter] > 0 {
            count += item.chapterLengths[chapter] * min(sentence, item.sentenceCounts[chapter]) / item.sentenceCounts[chapter]
        }
        return count
    }

    func position(_ id: String) -> (chapter: Int, sentence: Int)? {
        progress[id].map { ($0.chapter, $0.sentence) }
    }

    func setPosition(_ item: LibraryItem, chapter: Int, sentence: Int, finished: Bool = false) {
        var p = entry(item)
        p.chapter = chapter
        p.sentence = sentence
        p.finished = finished
        p.updatedAt = .now
        progress[item.id] = p
        saveProgress()
    }

    func markUnread(_ ids: Set<String>) {
        for item in books where ids.contains(item.id) { setPosition(item, chapter: 0, sentence: 0) }
    }

    func markFinished(_ ids: Set<String>) {
        for item in books where ids.contains(item.id) {
            let last = max(0, item.sentenceCounts.count - 1)
            setPosition(item, chapter: last, sentence: max(0, (item.sentenceCounts.last ?? 1) - 1), finished: true)
        }
    }

    func lastRead(_ item: LibraryItem) -> Date? {
        guard let p = progress[item.id], p.chapter > 0 || p.sentence > 0 || p.finished else { return nil }
        return p.updatedAt
    }

    // MARK: - Bookmarks

    func bookmarks(_ id: String?) -> [Bookmark] {
        guard let id else { return [] }
        return (progress[id]?.bookmarks ?? []).sorted { ($0.chapter, $0.sentence) < ($1.chapter, $1.sentence) }
    }

    @discardableResult
    func addBookmark(_ item: LibraryItem, chapter: Int, sentence: Int, excerpt: String, note: String) -> Bookmark {
        var p = entry(item)
        let bookmark = Bookmark(id: UUID(), chapter: chapter, sentence: sentence, note: note,
                                excerpt: String(excerpt.prefix(80)), createdAt: .now, updatedAt: .now)
        p.bookmarks.append(bookmark)
        progress[item.id] = p
        saveProgress()
        return bookmark
    }

    func updateBookmark(_ bookID: String, _ id: UUID, note: String) {
        guard let i = progress[bookID]?.bookmarks.firstIndex(where: { $0.id == id }) else { return }
        progress[bookID]?.bookmarks[i].note = note
        progress[bookID]?.bookmarks[i].updatedAt = .now
        saveProgress()
    }

    func deleteBookmarks(_ bookID: String, _ ids: Set<UUID>) {
        progress[bookID]?.bookmarks.removeAll { ids.contains($0.id) }
        saveProgress()
    }

    private func entry(_ item: LibraryItem) -> BookProgress {
        var p = progress[item.id] ?? BookProgress(title: item.title, authors: item.authors, chapter: 0, sentence: 0,
                                                  finished: false, updatedAt: .now, bookmarks: [])
        p.title = item.title
        p.authors = item.authors
        return p
    }

    // MARK: - Saving

    private func saveLibrary() {
        Storage.save(LibraryFile(books: books, folders: folders), to: Storage.libraryURL)
    }

    private func saveProgress() {
        Storage.save(ProgressFile(books: progress), to: Storage.progressURL)
    }
}
