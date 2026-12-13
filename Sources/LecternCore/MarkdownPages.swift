import Foundation

/// The files reading mode shows, under `lectern-epub://book/`: an EPUB's archive, or Markdown
/// rendered as pages.
public protocol PageSource: AnyObject, Sendable {
    /// The pages in reading order, as paths.
    var spine: [String] { get }
    func resource(at url: URL) throws -> (data: Data, mimeType: String)
}

extension EPUBPackage: PageSource {}

/// Markdown for reading mode: one HTML page per chapter, split where `MarkdownParser` starts
/// chapters (at `#` and `##` headings outside code), so a chapter's page is found by its index.
/// Images and links are relative to the file's folder, which the pages are served from.
public final class MarkdownPages: PageSource, @unchecked Sendable {
    public let spine: [String]
    private let bodies: [String]
    private let directory: URL

    public init(text: String, directory: URL) {
        self.directory = directory
        let lines = Self.lines(text)
        let refs = Self.linkReferences(lines)
        bodies = Self.sections(lines).map { Self.renderBlocks($0, refs: refs) }
        spine = bodies.indices.map(Self.pagePath)
    }

    static func pagePath(_ index: Int) -> String { "lectern-page-\(index).html" }

    /// The page paths of a Markdown file's chapters, or nil if the pages don't line up with them.
    public static func pagePaths(_ text: String, chapterCount: Int) -> [String]? {
        let count = sections(lines(text)).count
        return count == chapterCount ? (0..<count).map(pagePath) : nil
    }

    public func html(_ index: Int) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><style>\(Self.style)</style></head><body>
        \(bodies[index])
        </body></html>
        """
    }

    public func resource(at url: URL) throws -> (data: Data, mimeType: String) {
        guard let path = EPUBPackage.entryPath(url) else { throw CocoaError(.fileReadNoSuchFile) }
        if let index = spine.firstIndex(of: path) { return (Data(html(index).utf8), "text/html") }
        // Only files in the book's folder: a page may refer to ../ or an encoded %2e%2e/.
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        let file = directory.appending(path: path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/") else {
            throw CocoaError(.fileReadNoPermission)
        }
        return (try Data(contentsOf: file), EPUBPackage.mimeType(forExtension: file.pathExtension))
    }

    static let style = """
    body { font: 18px/1.8 "Hiragino Mincho ProN", "YuMincho", Georgia, serif; }
    h1, h2, h3, h4, h5, h6 { font-family: -apple-system, "Hiragino Sans", sans-serif; line-height: 1.4; }
    pre, code, kbd, samp, .math { font-family: ui-monospace, Menlo, monospace; }
    pre { white-space: pre-wrap; font-size: 14px; line-height: 1.5; padding: .8em 1em; border-radius: 6px; background: rgba(127, 127, 127, .12); }
    :not(pre) > code { font-size: .88em; padding: .1em .3em; border-radius: 3px; background: rgba(127, 127, 127, .15); }
    div.math { white-space: pre-wrap; font-size: 15px; margin: 1em 0; text-align: center; }
    table { border-collapse: collapse; margin: 1em 0; }
    th, td { padding: .3em .6em; border-bottom: 1px solid rgba(127, 127, 127, .35); }
    blockquote { margin-left: 0; padding-left: 1em; border-left: 3px solid rgba(127, 127, 127, .4); }
    hr { border: none; border-top: 1px solid rgba(127, 127, 127, .4); margin: 2em 0; }
    .footnote { font-size: .9em; }
    a { color: inherit; }
    """

    // MARK: - Chapters

    /// The lines after front matter, without HTML comments, as `MarkdownParser` reads them.
    static func lines(_ text: String) -> [String] {
        var text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = TextRules.replace(text, #"<!--.*?-->"#, with: "", options: [.dotMatchesLineSeparators])
        var lines = text.components(separatedBy: "\n")
        if let (_, end) = MarkdownParser.frontMatter(lines) { lines.removeFirst(end) }
        return lines
    }

    /// The lines split at top-level headings. A part with nothing to read (blank, or only an
    /// image) is no chapter for the parser, so it goes on the next page, or the last one.
    static func sections(_ lines: [String]) -> [[String]] {
        var parts: [[String]] = [[]]
        var fence: String?
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
            } else if TextRules.firstMatch(line, #"^ {0,3}#{1,2}(?:[ \t]|$)"#) != nil, !parts[parts.count - 1].isEmpty {
                parts.append([])
            }
            parts[parts.count - 1].append(line)
        }
        var sections: [[String]] = []
        var carried: [String] = []
        for part in parts {
            // A blank first line, so a part that starts with a `---` rule isn't read as front matter.
            if MarkdownParser.parse("\n" + part.joined(separator: "\n")).chapters.isEmpty {
                carried += part
            } else {
                sections.append(carried + part)
                carried = []
            }
        }
        if !carried.isEmpty, !sections.isEmpty { sections[sections.count - 1] += carried }
        return sections
    }

    static func linkReferences(_ lines: [String]) -> [String: String] {
        var refs: [String: String] = [:]
        for line in lines {
            if let m = TextRules.firstMatch(line, #"^ {0,3}\[([^\]^][^\]]*)\]:[ \t]*<?([^\s>]+)>?"#) {
                refs[m[1]!.lowercased()] = m[2]!
            }
        }
        return refs
    }

    // MARK: - Blocks

    /// The HTML of a Markdown fragment, without the page around it.
    public static func render(_ markdown: String) -> String {
        let lines = lines(markdown)
        return renderBlocks(lines, refs: linkReferences(lines))
    }

    private static let listItem = #"^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(.*)$"#

    static func renderBlocks(_ lines: [String], refs: [String: String]) -> String {
        var out: [String] = []
        var paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty else { return }
            out.append("<p>" + Inline(refs: refs).render(TextRules.joinLines(paragraph)) + "</p>")
            paragraph = []
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fence = String(trimmed.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                out.append("<pre><code>" + escape(code.joined(separator: "\n") + "\n") + "</code></pre>")
                continue
            }
            if trimmed.isEmpty {
                flush()
                i += 1
                continue
            }
            if trimmed.hasPrefix("$$") {
                flush()
                var math = [String(trimmed.dropFirst(2))]
                if trimmed.count > 2, trimmed.hasSuffix("$$") {
                    math = [String(trimmed.dropFirst(2).dropLast(2))]
                    i += 1
                } else {
                    i += 1
                    while i < lines.count {
                        let t = lines[i].trimmingCharacters(in: .whitespaces)
                        i += 1
                        if t.hasSuffix("$$") { math.append(String(t.dropLast(2))); break }
                        math.append(lines[i - 1])
                    }
                }
                let tex = math.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                out.append("<div class=\"math\">" + escape(tex) + "</div>")
                continue
            }
            if let m = TextRules.firstMatch(line, #"^ {0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$"#)
                ?? TextRules.firstMatch(line, #"^ {0,3}(#{1,6})$"#) {
                flush()
                let level = m[1]!.count
                out.append("<h\(level)>" + Inline(refs: refs).render(m.count > 2 ? m[2] ?? "" : "") + "</h\(level)>")
                i += 1
                continue
            }
            if TextRules.firstMatch(line, #"^ {0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#) != nil {
                flush()
                out.append("<hr>")
                i += 1
                continue
            }
            if i + 1 < lines.count, line.contains("|"), isTableSeparator(lines[i + 1]) {
                flush()
                let aligns = cells(lines[i + 1]).map { cell -> String in
                    let c = cell.trimmingCharacters(in: .whitespaces)
                    switch (c.hasPrefix(":"), c.hasSuffix(":")) {
                    case (true, true): return " style=\"text-align: center\""
                    case (true, false): return " style=\"text-align: left\""
                    case (false, true): return " style=\"text-align: right\""
                    default: return ""
                    }
                }
                func row(_ line: String, _ tag: String) -> String {
                    "<tr>" + cells(line).enumerated().map { j, cell in
                        "<\(tag)\(j < aligns.count ? aligns[j] : "")>" + Inline(refs: refs).render(cell.trimmingCharacters(in: .whitespaces)) + "</\(tag)>"
                    }.joined() + "</tr>"
                }
                var body: [String] = []
                let header = row(line, "th")
                i += 2
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, lines[i].contains("|") {
                    body.append(row(lines[i], "td"))
                    i += 1
                }
                out.append("<table>\n<thead>\(header)</thead>\n<tbody>\n" + body.joined(separator: "\n") + "\n</tbody>\n</table>")
                continue
            }
            if let m = TextRules.firstMatch(line, #"^ {0,3}\[\^([^\]]+)\]:[ \t]*(.*)$"#) {
                flush()
                let id = escape(m[1]!)
                out.append("<p class=\"footnote\" id=\"fn-\(id)\"><sup>\(id)</sup> " + Inline(refs: refs).render(m[2] ?? "") + "</p>")
                i += 1
                continue
            }
            if TextRules.firstMatch(line, #"^ {0,3}\[[^\]]+\]:[ \t]*\S+"#) != nil {
                i += 1
                continue
            }
            if TextRules.firstMatch(line, #"^[ \t]*>"#) != nil {
                flush()
                var quoted: [String] = []
                while i < lines.count, TextRules.firstMatch(lines[i], #"^[ \t]*>"#) != nil {
                    quoted.append(TextRules.replace(lines[i], #"^[ \t]*>[ \t]?"#, with: ""))
                    i += 1
                }
                out.append("<blockquote>\n" + renderBlocks(quoted, refs: refs) + "\n</blockquote>")
                continue
            }
            if TextRules.firstMatch(line, listItem) != nil {
                flush()
                let (html, next) = renderList(lines, from: i, refs: refs)
                out.append(html)
                i = next
                continue
            }
            if TextRules.firstMatch(trimmed, #"^</?(div|figure|figcaption|table|thead|tbody|tr|td|th|p|img|section|details|summary|blockquote|pre|ul|ol|li|aside|center|picture|video|audio|hr|br|h[1-6])\b"#) != nil {
                flush()
                var block: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    block.append(lines[i])
                    i += 1
                }
                out.append(block.joined(separator: "\n"))
                continue
            }
            paragraph.append(line)
            i += 1
        }
        flush()
        return out.joined(separator: "\n")
    }

    /// A list and the line after it. Items continue on lines indented past the marker; a blank
    /// line ends the list unless the next line belongs to it.
    private static func renderList(_ lines: [String], from start: Int, refs: [String: String]) -> (String, Int) {
        let first = TextRules.firstMatch(lines[start], listItem)!
        let indent = width(first[1]!)
        let ordered = first[2]!.first!.isNumber
        let contentIndent = indent + first[2]!.count + 1
        var items: [[String]] = []
        var i = start
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let next = lines[(i + 1)...].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { break }
                let nextIndent = width(String(next.prefix { $0 == " " || $0 == "\t" }))
                let sameList = TextRules.firstMatch(next, listItem).map { width($0[1]!) == indent && $0[2]!.first!.isNumber == ordered } ?? false
                guard nextIndent > indent || sameList else { break }
                items[items.count - 1].append("")
                i += 1
                continue
            }
            if let m = TextRules.firstMatch(line, listItem), width(m[1]!) <= indent + 1 {
                guard m[2]!.first!.isNumber == ordered else { break }
                let content = TextRules.replace(m[3]!, #"^\[[ xX]\][ \t]+"#) { $0.hasPrefix("[ ]") ? "☐ " : "☑ " }
                items.append([content])
                i += 1
                continue
            }
            let lineIndent = width(String(line.prefix { $0 == " " || $0 == "\t" }))
            if lineIndent > indent {
                items[items.count - 1].append(dedent(line, by: contentIndent))
            } else if TextRules.firstMatch(line, #"^ {0,3}(#|>|```|~~~|\||[-*_]([ \t]*[-*_]){2,})"#) == nil {
                items[items.count - 1].append(line.trimmingCharacters(in: .whitespaces))  // a lazy continuation
            } else {
                break
            }
            i += 1
        }
        let tag = ordered ? "ol" : "ul"
        let html = items.map { item -> String in
            var inner = renderBlocks(item, refs: refs)
            if inner.hasPrefix("<p>"), let end = inner.range(of: "</p>") {
                inner = String(inner[inner.index(inner.startIndex, offsetBy: 3) ..< end.lowerBound]) + inner[end.upperBound...]
            }
            return "<li>" + inner + (inner.contains("\n") ? "\n" : "") + "</li>"
        }
        return ("<\(tag)>\n" + html.joined(separator: "\n") + "\n</\(tag)>", i)
    }

    private static func width(_ whitespace: String) -> Int {
        whitespace.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func dedent(_ line: String, by count: Int) -> String {
        var removed = 0
        var index = line.startIndex
        while index < line.endIndex, removed < count, line[index] == " " || line[index] == "\t" {
            removed += line[index] == "\t" ? 4 : 1
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        line.contains("-") && TextRules.firstMatch(line, #"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#) != nil
    }

    private static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|"), !s.hasSuffix("\\|") { s.removeLast() }
        var cells: [String] = [], cell = "", escaped = false
        for c in s {
            if c == "|", !escaped { cells.append(cell); cell = "" } else { cell.append(c) }
            escaped = c == "\\" && !escaped
        }
        cells.append(cell)
        return cells.map { $0.replacingOccurrences(of: "\\|", with: "|") }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Inline

    /// Inline Markdown to HTML. Spans that must not be touched again (code, links, raw HTML) are
    /// set aside as placeholders, the rest is escaped and given emphasis, then the spans go back.
    private final class Inline {
        let refs: [String: String]
        private var spans: [String] = []

        init(refs: [String: String]) { self.refs = refs }

        /// The characters that mark set-aside spans are written as entities when the text has them.
        func render(_ text: String) -> String {
            let text = text.replacingOccurrences(of: "\u{E000}", with: "&#xE000;").replacingOccurrences(of: "\u{E001}", with: "&#xE001;")
            return restore(renderKeepingSpans(text))
        }

        private func renderKeepingSpans(_ text: String) -> String {
            var s = text
            s = sub(s, #"\\([\\`*_{}\[\]()#+\-.!>|~$])"#) { self.keep(escape($0[1]!)) }
            s = sub(s, #"(`+)(.+?)\1"#) { self.keep("<code>" + escape($0[2]!.trimmingCharacters(in: .whitespaces)) + "</code>") }
            s = sub(s, #"\$(?![\s$])([^$\n]+?)(?<!\s)\$(?!\d)"#) { self.keep("<span class=\"math\">" + escape($0[1]!) + "</span>") }
            s = sub(s, #"!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#) {
                self.keep("<img src=\"\(escape($0[2]!))\" alt=\"\(escape($0[1]!))\">")
            }
            s = sub(s, #"\[\^([^\]]+)\]"#) { self.keep("<sup><a href=\"#fn-\(escape($0[1]!))\">\(escape($0[1]!))</a></sup>") }
            s = sub(s, #"\[([^\]]+)\]\(\s*<?([^)\s>]*)>?(?:\s+"[^"]*")?\s*\)"#) { self.link($0[1]!, $0[2]!) }
            s = sub(s, #"\[([^\]]+)\]\[([^\]]*)\]"#) { m in
                let key = (m[2]!.isEmpty ? m[1]! : m[2]!).lowercased()
                return self.refs[key].map { self.link(m[1]!, $0) } ?? m[0]!
            }
            s = sub(s, #"\[([^\]]+)\](?![(\[])"#) { m in self.refs[m[1]!.lowercased()].map { self.link(m[1]!, $0) } ?? m[0]! }
            s = sub(s, #"<((?:https?|mailto):[^>\s]+)>"#) { self.keep("<a href=\"\(escape($0[1]!))\">\(escape($0[1]!))</a>") }
            s = sub(s, #"</?[A-Za-z][A-Za-z0-9-]*(?:\s[^<>]*)?/?>"#) { self.keep($0[0]!) }
            s = sub(s, #"&(?:#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]*);"#) { self.keep($0[0]!) }
            s = escape(s)
            s = TextRules.replace(s, #"\*\*(.+?)\*\*"#, with: "<strong>$1</strong>")
            s = TextRules.replace(s, #"(?<![\p{L}\p{N}_])__(.+?)__(?![\p{L}\p{N}_])"#, with: "<strong>$1</strong>")
            s = TextRules.replace(s, #"\*(?!\s)(.+?)(?<!\s)\*"#, with: "<em>$1</em>")
            s = TextRules.replace(s, #"(?<![\p{L}\p{N}_])_(?!\s)(.+?)(?<!\s)_(?![\p{L}\p{N}_])"#, with: "<em>$1</em>")
            s = TextRules.replace(s, #"~~(.+?)~~"#, with: "<del>$1</del>")
            return s
        }

        private func link(_ text: String, _ href: String) -> String {
            keep("<a href=\"\(escape(href))\">" + renderKeepingSpans(text) + "</a>")
        }

        private func keep(_ html: String) -> String {
            spans.append(html)
            return "\u{E000}\(spans.count - 1)\u{E001}"
        }

        private func restore(_ text: String) -> String {
            // Spans can hold spans (a link's text), so restore until nothing changes.
            var s = text
            while true {
                let restored = sub(s, "\u{E000}([0-9]+)\u{E001}") { m in
                    Int(m[1]!).flatMap { self.spans.indices.contains($0) ? self.spans[$0] : nil } ?? m[0]!
                }
                if restored == s { return s }
                s = restored
            }
        }

        private func sub(_ text: String, _ pattern: String, _ transform: ([String?]) -> String) -> String {
            let regex = try! NSRegularExpression(pattern: pattern)
            let ns = text as NSString
            var result = "", last = 0
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) }
                result += transform(groups)
                last = m.range.location + m.range.length
            }
            return result + ns.substring(from: last)
        }
    }
}

/// Read mode for plain text, which has no markup of its own: a page per chapter, made from the
/// parsed headings and paragraphs, so the page and the sentences match exactly.
public final class ContentPages: PageSource, @unchecked Sendable {
    public let spine: [String]
    private let bodies: [String]

    public init(content: BookContent) {
        bodies = content.chapters.map { chapter in
            chapter.blocks.compactMap { block -> String? in
                let text = block.sentences.enumerated().map { i, sentence in
                    sentence + (i + 1 < block.sentences.count ? TextRules.separator(after: sentence) : "")
                }.joined()
                switch block.kind {
                case .heading: return "<h2>" + MarkdownPages.escape(text) + "</h2>"
                case .paragraph: return "<p>" + MarkdownPages.escape(text) + "</p>"
                case .code, .table: return nil
                }
            }.joined(separator: "\n")
        }
        spine = bodies.indices.map(MarkdownPages.pagePath)
    }

    public func resource(at url: URL) throws -> (data: Data, mimeType: String) {
        guard let path = EPUBPackage.entryPath(url), let index = spine.firstIndex(of: path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><style>\(MarkdownPages.style)</style></head><body>
        \(bodies[index])
        </body></html>
        """
        return (Data(html.utf8), "text/html")
    }
}
