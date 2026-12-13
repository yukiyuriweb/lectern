import CoreGraphics
import Foundation
import ImageIO
import LecternCore

/// Parsing and caching, off the main actor.
nonisolated enum Importer {
    struct Known: Sendable {
        var id: String
        var fileModified: Date?
    }

    /// Imports one file. Returns nil when a book at the same path, unchanged since it was imported, is already known.
    static func importFile(at url: URL, folderID: UUID?, known: [String: Known]) throws -> LibraryItem? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let existing = known[url.path], existing.fileModified == modified { return nil }

        let data = try Data(contentsOf: url)
        let id = BookParser.identifier(of: data)
        let parsed = try BookParser.parse(data: data, filename: url.lastPathComponent)
        let coverFile = try writeCache(parsed, id: id)

        let content = parsed.content
        return LibraryItem(
            id: id,
            bookmark: try? url.bookmarkData(),
            path: url.path,
            format: BookFormat(fileExtension: url.pathExtension) ?? .text,
            title: content.title,
            authors: content.authors,
            language: content.language,
            addedAt: .now,
            fileModified: modified,
            sentenceCounts: content.chapters.map(\.sentenceCount),
            chapterLengths: content.chapters.map(\.characterCount),
            coverFile: coverFile,
            tint: parsed.cover.flatMap(dominantColor),
            folderID: folderID
        )
    }

    /// The book's text, from the cache, or parsed again from the file if the cache was cleared.
    static func loadContent(for item: LibraryItem) throws -> BookContent {
        let cached = Storage.cacheDirectory(for: item.id).appending(path: "content.json")
        // Caches written before chapters recorded their page lack it, which reading mode needs.
        if let content = Storage.load(BookContent.self, from: cached),
           !ReaderMode.available(for: item) || content.chapters.allSatisfy({ $0.source != nil }) {
            return content
        }
        guard let url = resolve(item) else { throw CocoaError(.fileNoSuchFile) }
        let data = try Data(contentsOf: url)
        let parsed = try BookParser.parse(data: data, filename: url.lastPathComponent)
        _ = try writeCache(parsed, id: item.id)
        return parsed.content
    }

    /// The file's current location, following it if it was moved or renamed.
    static func resolve(_ item: LibraryItem) -> URL? {
        if let bookmark = item.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return FileManager.default.fileExists(atPath: item.path) ? URL(filePath: item.path) : nil
    }

    static func resolve(_ folder: WatchedFolder) -> URL? {
        if let bookmark = folder.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &stale) {
                return url
            }
        }
        return URL(filePath: folder.path, directoryHint: .isDirectory)
    }

    /// The readable files under a folder, skipping hidden files and packages.
    static func files(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var urls: [URL] = []
        for case let url as URL in enumerator where BookFormat(fileExtension: url.pathExtension) != nil {
            if (try? url.resourceValues(forKeys: Set(keys)))?.isRegularFile == true { urls.append(url) }
        }
        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func removeCache(id: String) {
        try? FileManager.default.removeItem(at: Storage.cacheDirectory(for: id))
    }

    private static func writeCache(_ parsed: ParsedBook, id: String) throws -> String? {
        let dir = Storage.cacheDirectory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Storage.encoder.encode(parsed.content).write(to: dir.appending(path: "content.json"), options: .atomic)
        guard let cover = parsed.cover else { return nil }
        let name = "cover." + (parsed.coverExtension ?? "img")
        try cover.write(to: dir.appending(path: name), options: .atomic)
        return name
    }

    /// The most common saturated hue of an image, as "#RRGGBB": the cover's accent colour.
    static func dominantColor(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 48,
              ] as CFDictionary)
        else { return nil }
        let size = 24
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        // Weight each pixel by its saturation into 12 hue bins, then average the winning bin.
        var bins = [(weight: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
            guard maxC > 0.2, maxC < 0.98 || delta > 0.3 else { continue }
            let saturation = delta / maxC
            guard saturation > 0.25 else { continue }
            var hue: Double
            if maxC == r { hue = (g - b) / delta } else if maxC == g { hue = 2 + (b - r) / delta } else { hue = 4 + (r - g) / delta }
            hue = (hue < 0 ? hue + 6 : hue) / 6
            let bin = min(11, Int(hue * 12))
            let w = saturation * maxC
            bins[bin].weight += w
            bins[bin].r += r * w
            bins[bin].g += g * w
            bins[bin].b += b * w
        }
        guard let best = bins.max(by: { $0.weight < $1.weight }), best.weight > 0.5 else { return nil }
        let rgb = [best.r, best.g, best.b].map { Int(($0 / best.weight * 255).rounded()) }
        return String(format: "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])
    }
}
