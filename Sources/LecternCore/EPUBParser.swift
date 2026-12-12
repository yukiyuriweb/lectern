import Foundation

/// EPUB to chapters: one chapter per document of the spine, titled from the table of contents.
/// The package parsing follows Quire's.
public enum EPUBParser {
    public enum EPUBError: LocalizedError {
        case notEPUB, drm

        public var errorDescription: String? {
            switch self {
            case .notEPUB: String(localized: "The file isn't a valid EPUB.")
            case .drm: String(localized: "The book is protected by DRM and can't be opened.")
            }
        }
    }

    static let root = URL(string: "lectern-epub://book/")!

    public static func parse(data: Data, fallbackTitle: String) throws -> ParsedBook {
        let archive = try ZipArchive(data: data)
        try checkEncryption(archive)

        guard let container = try? xml(archive.read("META-INF/container.xml")),
              let rootfile = elements(container, "rootfile").first,
              let opfPath = attr(rootfile, "full-path"),
              let opf = try? xml(archive.read(opfPath))
        else { throw EPUBError.notEPUB }
        let opfURL = root.appendingPathComponent(opfPath)

        var manifest: [String: (url: URL, type: String, properties: [Substring])] = [:]
        for item in elements(opf, "item") {
            guard let id = attr(item, "id"), let href = attr(item, "href"), let url = resolve(href, against: opfURL) else { continue }
            manifest[id] = (url, attr(item, "media-type") ?? "", (attr(item, "properties") ?? "").split(separator: " "))
        }

        let spine = elements(opf, "itemref").filter { attr($0, "linear") != "no" }
            .compactMap { attr($0, "idref").flatMap { manifest[$0]?.url } }
        guard !spine.isEmpty else { throw EPUBError.notEPUB }

        // Chapter titles from the navigation document (EPUB 3) or the NCX (EPUB 2): the first entry
        // that points into each document.
        var tocTitles: [String: String] = [:]
        var toc: [(URL, String)] = []
        if let nav = manifest.values.first(where: { $0.properties.contains("nav") }) {
            toc = (try? navTOC(archive, nav.url)) ?? []
        }
        if toc.isEmpty {
            let ncxID = elements(opf, "spine").first.flatMap { attr($0, "toc") }
            if let ncx = ncxID.flatMap({ manifest[$0] }) ?? manifest.values.first(where: { $0.type == "application/x-dtbncx+xml" }) {
                toc = (try? ncxTOC(archive, ncx.url)) ?? []
            }
        }
        for (url, title) in toc {
            guard let path = entryPath(url), !title.isEmpty, tocTitles[path] == nil else { continue }
            tocTitles[path] = title
        }

        var chapters: [Chapter] = []
        for url in spine {
            guard let path = entryPath(url), let data = try? archive.read(path) else { continue }
            guard let blocks = try? blocks(fromXHTML: data), blocks.contains(where: { !$0.sentences.isEmpty }) else { continue }
            let heading = blocks.first { $0.kind == .heading }.map { $0.sentences.joined(separator: " ") }
            chapters.append(Chapter(title: tocTitles[path] ?? heading, blocks: blocks))
        }

        let titles = elements(opf, "title").map(text).filter { !$0.isEmpty }
        let authors = elements(opf, "creator").map(text).filter { !$0.isEmpty }
        let declared = elements(opf, "language").map(text).first { !$0.isEmpty }
        let language = declared.map { String($0.split(separator: "-").first ?? "").lowercased() }
            .flatMap { $0.isEmpty ? nil : $0 } ?? TextRules.detectLanguage(chapters)

        // EPUB 3 marks the cover item; EPUB 2 names it in <meta name="cover" content="id">
        // (some books put the href there instead). Failing both, an image called "cover".
        let images = manifest.filter { $0.value.type.hasPrefix("image/") && $0.value.type != "image/svg+xml" }
        let coverMeta = elements(opf, "meta").first { attr($0, "name") == "cover" }.flatMap { attr($0, "content") }
        let cover = images.values.first { $0.properties.contains("cover-image") }?.url
            ?? coverMeta.flatMap { images[$0]?.url ?? resolve($0, against: opfURL) }.flatMap { url in
                images.values.contains { $0.url == url } ? url : nil
            }
            ?? images.sorted { $0.key < $1.key }.first {
                $0.key.lowercased().contains("cover") || $0.value.url.lastPathComponent.lowercased().contains("cover")
            }?.value.url
        let coverData = cover.flatMap(entryPath).flatMap { try? archive.read($0) }

        return ParsedBook(
            content: BookContent(title: titles.first ?? fallbackTitle, authors: authors, language: language, chapters: chapters),
            cover: coverData,
            coverExtension: coverData == nil ? nil : cover?.pathExtension.lowercased()
        )
    }

    // MARK: - XHTML text

    static let skipped: Set<String> = ["rt", "rp", "script", "style", "head", "title", "svg", "math", "noscript"]
    static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    static let blockElements: Set<String> = [
        "p", "div", "li", "ul", "ol", "dl", "dt", "dd", "blockquote", "section", "article", "aside", "header",
        "footer", "nav", "figure", "figcaption", "hr", "body", "main", "address", "caption",
    ]

    /// The blocks of one XHTML document: block elements become paragraphs, ruby readings are dropped,
    /// `<pre>` and `<table>` become skipped code and table blocks.
    ///
    /// Read with `XMLParser` rather than `XMLDocument`, which drops whitespace-only text such as the
    /// space in `<b>a</b> <i>b</i>`.
    public static func blocks(fromXHTML data: Data) throws -> [Block] {
        if let blocks = TextWalker.run(data) { return blocks }
        // Undeclared HTML entities such as &nbsp; make the document invalid XML: decode them and retry,
        // then fall back to letting XMLDocument tidy the markup.
        if let text = String(data: data, encoding: .utf8) {
            let decoded = TextRules.replace(text, #"&([A-Za-z]+);"#) { match in
                let name = String(match.dropFirst().dropLast())
                if ["amp", "lt", "gt", "quot", "apos"].contains(name) { return match }
                return htmlEntities[name] ?? TextRules.entities[name] ?? " "
            }
            if let blocks = TextWalker.run(Data(decoded.utf8)) { return blocks }
        }
        let tidy = try XMLDocument(data: data, options: .documentTidyXML)
        if let blocks = TextWalker.run(tidy.xmlData) { return blocks }
        throw EPUBError.notEPUB
    }

    static let htmlEntities: [String: String] = [
        "nbsp": "\u{00A0}", "ensp": " ", "emsp": " ", "thinsp": " ", "mdash": "—", "ndash": "–", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»", "middot": "·",
        "copy": "©", "reg": "®", "trade": "™", "times": "×", "divide": "÷", "bull": "•", "deg": "°",
    ]

    private final class TextWalker: NSObject, XMLParserDelegate {
        var blocks: [Block] = []
        var buffer = ""
        var kind: Block.Kind = .paragraph
        var inBody = false
        var skipDepth = 0
        var opaqueDepth = 0

        static func run(_ data: Data) -> [Block]? {
            let walker = TextWalker()
            let parser = XMLParser(data: data)
            parser.delegate = walker
            parser.shouldResolveExternalEntities = false
            guard parser.parse() else { return nil }
            walker.flush()
            return walker.blocks
        }

        func flush() {
            if let block = TextRules.blocks(fromParagraph: buffer, kind: kind) { blocks.append(block) }
            buffer = ""
            kind = .paragraph
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = localName(elementName)
            if name == "body" { inBody = true }
            guard inBody else { return }
            if skipDepth > 0 || skipped.contains(name) {
                skipDepth += 1
                return
            }
            if opaqueDepth > 0 || name == "pre" || name == "table" {
                if opaqueDepth == 0 {
                    flush()
                    blocks.append(Block(kind: name == "pre" ? .code : .table, sentences: []))
                }
                opaqueDepth += 1
                return
            }
            if name == "br" {
                buffer += "\n"
            } else if headings.contains(name) {
                flush()
                kind = .heading
            } else if blockElements.contains(name) {
                flush()
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = localName(elementName)
            guard inBody else { return }
            if skipDepth > 0 {
                skipDepth -= 1
                return
            }
            if opaqueDepth > 0 {
                opaqueDepth -= 1
                return
            }
            if headings.contains(name) || blockElements.contains(name) { flush() }
            if name == "body" { inBody = false }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inBody, skipDepth == 0, opaqueDepth == 0 { buffer += string }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if inBody, skipDepth == 0, opaqueDepth == 0 { buffer += String(decoding: CDATABlock, as: UTF8.self) }
        }

        private func localName(_ name: String) -> String {
            String(name.split(separator: ":").last ?? Substring(name)).lowercased()
        }
    }

    // MARK: - Package

    /// Font obfuscation is harmless (we only lose the embedded font); any other encryption is DRM.
    private static func checkEncryption(_ archive: ZipArchive) throws {
        guard archive.contains("META-INF/encryption.xml") else { return }
        let fontObfuscation: Set = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
        let doc = try xml(archive.read("META-INF/encryption.xml"))
        for method in elements(doc, "EncryptionMethod") where !fontObfuscation.contains(attr(method, "Algorithm") ?? "") {
            throw EPUBError.drm
        }
    }

    private static func navTOC(_ archive: ZipArchive, _ url: URL) throws -> [(URL, String)] {
        guard let path = entryPath(url) else { return [] }
        let doc = try xml(archive.read(path))
        let navs = elements(doc, "nav")
        guard let nav = navs.first(where: { (attr($0, "type") ?? "").split(separator: " ").contains("toc") }) ?? navs.first
        else { return [] }
        return descendants(nav, "a").compactMap { a in
            attr(a, "href").flatMap { resolve($0, against: url) }.map { ($0, text(a)) }
        }
    }

    private static func ncxTOC(_ archive: ZipArchive, _ url: URL) throws -> [(URL, String)] {
        guard let path = entryPath(url) else { return [] }
        let doc = try xml(archive.read(path))
        return elements(doc, "navPoint").compactMap { point in
            let label = children(point, "navLabel").first.flatMap { children($0, "text").first }
            let src = children(point, "content").first.flatMap { attr($0, "src") }
            guard let url = src.flatMap({ resolve($0, against: url) }) else { return nil }
            return (url, label.map(text) ?? "")
        }
    }

    // MARK: - URLs

    static func entryPath(_ url: URL) -> String? {
        guard url.scheme == root.scheme else { return nil }
        return String(url.path.dropFirst())
    }

    static func resolve(_ href: String, against base: URL) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.insert("#")
        let url = URL(string: href, relativeTo: base)
            ?? href.addingPercentEncoding(withAllowedCharacters: allowed).flatMap { URL(string: $0, relativeTo: base) }
        return url?.absoluteURL.standardized
    }

    // MARK: - XML helpers (namespace prefixes are ignored; elements and attributes match by local name)

    static func xml(_ data: Data) throws -> XMLDocument {
        do {
            return try XMLDocument(data: data)
        } catch {
            // Tolerate sloppy documents, e.g. HTML entities such as &nbsp; that XHTML doesn't declare.
            return try XMLDocument(data: data, options: .documentTidyXML)
        }
    }

    private static func elements(_ doc: XMLNode, _ name: String) -> [XMLElement] {
        (try? doc.nodes(forXPath: "//*[local-name()='\(name)']"))?.compactMap { $0 as? XMLElement } ?? []
    }

    private static func descendants(_ element: XMLElement, _ name: String) -> [XMLElement] {
        (try? element.nodes(forXPath: ".//*[local-name()='\(name)']"))?.compactMap { $0 as? XMLElement } ?? []
    }

    private static func children(_ element: XMLElement, _ name: String) -> [XMLElement] {
        (element.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }

    private static func attr(_ element: XMLElement, _ name: String) -> String? {
        element.attributes?.first { $0.localName == name }?.stringValue
    }

    /// Text content with runs of whitespace collapsed, as it would be displayed.
    private static func text(_ element: XMLElement) -> String {
        TextRules.collapseWhitespace(element.stringValue ?? "")
    }
}
