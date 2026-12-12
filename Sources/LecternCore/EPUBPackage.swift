import Foundation

/// An EPUB's archive, package document and reading order: what the parser reads text from and
/// what reading mode serves to the web view, under `lectern-epub://book/<path in archive>` URLs so
/// relative links, images and stylesheets resolve as they do in the archive.
public final class EPUBPackage: @unchecked Sendable {
    public static let scheme = "lectern-epub"
    public static let root = URL(string: "lectern-epub://book/")!

    /// The documents in reading order (the linear items of the spine), as paths in the archive.
    public let spine: [String]
    public let title: String?
    public let authors: [String]
    /// The cover image's path in the archive, if the package names one.
    public let cover: String?
    let archive: ZipArchive
    let opf: XMLDocument
    let opfURL: URL
    let manifest: [String: (url: URL, type: String, properties: [Substring])]
    private let mediaTypes: [String: String]

    public init(data: Data) throws {
        archive = try ZipArchive(data: data)
        try Self.checkEncryption(archive)

        guard let container = try? EPUBParser.xml(archive.read("META-INF/container.xml")),
              let rootfile = EPUBParser.elements(container, "rootfile").first,
              let opfPath = EPUBParser.attr(rootfile, "full-path"),
              let opf = try? EPUBParser.xml(archive.read(opfPath))
        else { throw EPUBParser.EPUBError.notEPUB }
        self.opf = opf
        opfURL = Self.url(forEntry: opfPath)

        var manifest: [String: (url: URL, type: String, properties: [Substring])] = [:]
        var types: [String: String] = [:]
        for item in EPUBParser.elements(opf, "item") {
            guard let id = EPUBParser.attr(item, "id"), let href = EPUBParser.attr(item, "href"),
                  let url = EPUBParser.resolve(href, against: opfURL) else { continue }
            let type = EPUBParser.attr(item, "media-type") ?? ""
            manifest[id] = (url, type, (EPUBParser.attr(item, "properties") ?? "").split(separator: " "))
            if let path = Self.entryPath(url) { types[path] = type }
        }
        self.manifest = manifest
        mediaTypes = types

        spine = EPUBParser.elements(opf, "itemref").filter { EPUBParser.attr($0, "linear") != "no" }
            .compactMap { EPUBParser.attr($0, "idref").flatMap { manifest[$0]?.url }.flatMap(Self.entryPath) }
        guard !spine.isEmpty else { throw EPUBParser.EPUBError.notEPUB }

        title = EPUBParser.elements(opf, "title").map(EPUBParser.text).first { !$0.isEmpty }
        authors = EPUBParser.elements(opf, "creator").map(EPUBParser.text).filter { !$0.isEmpty }

        // EPUB 3 marks the cover item; EPUB 2 names it in <meta name="cover" content="id">
        // (some books put the href there instead). Failing both, an image called "cover".
        let images = manifest.filter { $0.value.type.hasPrefix("image/") && $0.value.type != "image/svg+xml" }
        let coverMeta = EPUBParser.elements(opf, "meta").first { EPUBParser.attr($0, "name") == "cover" }
            .flatMap { EPUBParser.attr($0, "content") }
        let opfURL = opfURL
        let coverURL = images.values.first { $0.properties.contains("cover-image") }?.url
            ?? coverMeta.flatMap { images[$0]?.url ?? EPUBParser.resolve($0, against: opfURL) }.flatMap { url in
                images.values.contains { $0.url == url } ? url : nil
            }
            ?? images.sorted { $0.key < $1.key }.first {
                $0.key.lowercased().contains("cover") || $0.value.url.lastPathComponent.lowercased().contains("cover")
            }?.value.url
        cover = coverURL.flatMap(Self.entryPath)
    }

    /// The file at a `lectern-epub://book/` URL, with its MIME type.
    public func resource(at url: URL) throws -> (data: Data, mimeType: String) {
        guard let path = Self.entryPath(url) else { throw CocoaError(.fileReadNoSuchFile) }
        let data = try archive.read(path)
        let type = mediaTypes[path].flatMap { $0.isEmpty ? nil : $0 } ?? Self.mimeType(forExtension: (path as NSString).pathExtension)
        return (data, type)
    }

    public static func url(forEntry path: String) -> URL { root.appendingPathComponent(path) }

    /// The path in the archive of a `lectern-epub://book/` URL, without its fragment.
    public static func entryPath(_ url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        return String(url.path.dropFirst())
    }

    /// Font obfuscation is harmless (we only lose the embedded font); any other encryption is DRM.
    private static func checkEncryption(_ archive: ZipArchive) throws {
        guard archive.contains("META-INF/encryption.xml") else { return }
        let fontObfuscation: Set = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
        let doc = try EPUBParser.xml(archive.read("META-INF/encryption.xml"))
        for method in EPUBParser.elements(doc, "EncryptionMethod")
        where !fontObfuscation.contains(EPUBParser.attr(method, "Algorithm") ?? "") {
            throw EPUBParser.EPUBError.drm
        }
    }

    static func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "xhtml", "xht": "application/xhtml+xml"
        case "html", "htm": "text/html"
        case "css": "text/css"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "otf": "font/otf"
        case "ttf": "font/ttf"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        default: "application/octet-stream"
        }
    }
}
