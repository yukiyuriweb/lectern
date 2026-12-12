import Foundation

/// Markdown to chapters: `#` and `##` headings start chapters, markup is removed, code and tables are skipped.
public enum MarkdownParser {
    public struct Result: Sendable, Equatable {
        public var title: String?
        public var authors: [String]
        public var chapters: [Chapter]
    }

    public static func parse(_ source: String) -> Result {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        text = TextRules.replace(text, #"<!--.*?-->"#, with: "", options: [.dotMatchesLineSeparators])
        var lines = text.components(separatedBy: "\n")

        var title: String?
        var authors: [String] = []
        if let (fields, end) = frontMatter(lines) {
            title = fields["title"]?.first
            authors = fields["author"] ?? fields["authors"] ?? []
            lines.removeFirst(end)
        }

        var chapters: [Chapter] = []
        var chapter = Chapter(title: nil, blocks: [])
        var paragraph: [String] = []

        func flush() {
            if let block = TextRules.blocks(fromParagraph: cleanInline(paragraph.joined(separator: "\n")), kind: .paragraph) {
                chapter.blocks.append(block)
            }
            paragraph = []
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let fence = fenceMarker(trimmed) {
                flush()
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { i += 1 }
                chapter.blocks.append(Block(kind: .code, sentences: []))
                i += 1
                continue
            }
            if trimmed.isEmpty {
                flush()
                i += 1
                continue
            }
            if let m = TextRules.firstMatch(line, #"^ {0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$"#) ?? TextRules.firstMatch(line, #"^ {0,3}(#{1,6})$"#) {
                flush()
                let level = m[1]!.count
                let heading = TextRules.collapseWhitespace(cleanInline(m.count > 2 ? m[2] ?? "" : ""))
                if level <= 2 {
                    if !chapter.blocks.isEmpty { chapters.append(chapter) }
                    chapter = Chapter(title: heading.isEmpty ? nil : heading, blocks: [])
                    if title == nil, level == 1, !heading.isEmpty { title = heading }
                }
                if let block = TextRules.blocks(fromParagraph: heading, kind: .heading) { chapter.blocks.append(block) }
                i += 1
                continue
            }
            if TextRules.firstMatch(line, #"^ {0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#) != nil {
                flush()
                i += 1
                continue
            }
            if i + 1 < lines.count, line.contains("|"), isTableSeparator(lines[i + 1]) {
                flush()
                i += 2
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, lines[i].contains("|") { i += 1 }
                chapter.blocks.append(Block(kind: .table, sentences: []))
                continue
            }
            if let m = TextRules.firstMatch(line, #"^ {0,3}\[\^[^\]]+\]:[ \t]*(.*)$"#) {
                // A footnote definition: keep its text as a paragraph of its own.
                flush()
                paragraph = [m[1] ?? ""]
                i += 1
                continue
            }
            if TextRules.firstMatch(line, #"^ {0,3}\[[^\]]+\]:[ \t]*\S+"#) != nil {
                i += 1  // a link reference definition
                continue
            }

            var content = line
            if TextRules.firstMatch(content, #"^[ \t]*>"#) != nil {
                content = TextRules.replace(content, #"^[ \t]*(?:>[ \t]?)+"#, with: "")
                if content.trimmingCharacters(in: .whitespaces).isEmpty {
                    flush()
                    i += 1
                    continue
                }
            }
            if let m = TextRules.firstMatch(content, #"^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?(.*)$"#) {
                // Each list item is read as its own paragraph.
                flush()
                content = m[1] ?? ""
            }
            paragraph.append(content)
            i += 1
        }
        flush()
        if !chapter.blocks.isEmpty { chapters.append(chapter) }
        return Result(title: title, authors: authors, chapters: chapters)
    }

    /// Removes inline markup, keeping what would be read: link text, inline code, emphasized words.
    public static func cleanInline(_ text: String) -> String {
        var s = text
        s = TextRules.replace(s, #"!\[[^\]]*\]\([^)]*\)"#, with: "")                 // images
        s = TextRules.replace(s, #"\[\^[^\]]+\]"#, with: "")                         // footnote references
        s = TextRules.replace(s, #"\[([^\]]*)\]\([^)]*\)"#, with: "$1")             // inline links
        s = TextRules.replace(s, #"\[([^\]]*)\]\[[^\]]*\]"#, with: "$1")            // reference links
        s = TextRules.replace(s, #"<(?:https?|mailto):[^>\s]*>"#, with: "")          // autolinks
        s = TextRules.replace(s, #"https?://[^\s)）」』>]+"#, with: "")               // bare URLs
        s = TextRules.replace(s, #"<(rt|rp)\b[^>]*>.*?</\1\s*>"#, with: "", options: [.caseInsensitive, .dotMatchesLineSeparators])
        s = TextRules.replace(s, #"</?[A-Za-z][^>]*>"#, with: "")                    // other HTML tags
        s = TextRules.replace(s, #"(`+)(.*?)\1"#, with: "$2")                        // inline code keeps its text
        s = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "").replacingOccurrences(of: "*", with: "")
        s = TextRules.replace(s, #"(?<![\p{L}\p{N}])_|_(?![\p{L}\p{N}])"#, with: "")  // _emphasis_, not snake_case
        s = TextRules.replace(s, #"\\([\\`*_{}\[\]()#+\-.!>|])"#, with: "$1")       // backslash escapes
        return TextRules.decodeEntities(s)
    }

    private static func fenceMarker(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        line.contains("-") && TextRules.firstMatch(line, #"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#) != nil
    }

    /// YAML front matter between `---` lines at the top: `title`, and `author` or `authors`
    /// as a string, a `[a, b]` list or `- item` lines. Returns the fields and the number of lines it spans.
    private static func frontMatter(_ lines: [String]) -> ([String: [String]], Int)? {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) })
        else { return nil }
        var fields: [String: [String]] = [:]
        var key: String?
        for line in lines[1..<end] {
            if let m = TextRules.firstMatch(line, #"^([A-Za-z_]+):[ \t]*(.*)$"#) {
                key = m[1]!.lowercased()
                let value = m[2]!.trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("[") {
                    fields[key!] = value.dropFirst().dropLast().split(separator: ",").map { unquote(String($0)) }.filter { !$0.isEmpty }
                } else if !value.isEmpty {
                    fields[key!] = [unquote(value)]
                }
            } else if let key, let m = TextRules.firstMatch(line, #"^[ \t]+-[ \t]+(.*)$"#) {
                fields[key, default: []].append(unquote(m[1]!))
            }
        }
        return (fields, end + 1)
    }

    private static func unquote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, let f = t.first, f == t.last, f == "\"" || f == "'" { t = String(t.dropFirst().dropLast()) }
        return t
    }
}
