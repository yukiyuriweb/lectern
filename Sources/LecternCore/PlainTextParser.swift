import Foundation

/// Plain text, including Aozora Bunko files: one chapter of paragraphs.
public enum PlainTextParser {
    public struct Result: Sendable, Equatable {
        public var title: String?
        public var authors: [String]
        public var chapters: [Chapter]
    }

    static let paragraphEnders: Set<Character> = ["。", "！", "？", "」", "』", "）"]
    static let paragraphStarters: Set<Character> = ["\u{3000}", "「", "『", "（"]

    public static func parse(_ source: String) -> Result {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var lines = text.components(separatedBy: "\n")
        var title: String?
        var authors: [String] = []

        // Aozora Bunko: title and author, then a notes block between lines of dashes; the colophon
        // after "底本：" is not part of the work.
        let isRule = { (line: String) in line.count >= 10 && line.allSatisfy { $0 == "-" } }
        if let first = lines.prefix(30).firstIndex(where: isRule),
           let second = lines[(first + 1)...].prefix(60).firstIndex(where: isRule) {
            let header = lines[..<first].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            title = header.first
            if header.count > 1 { authors = [header.last!] }
            lines = Array(lines[(second + 1)...])
        }
        if title != nil, let colophon = lines.firstIndex(where: { $0.hasPrefix("底本：") }) {
            lines = Array(lines[..<colophon])
        }

        var blocks: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if let block = TextRules.blocks(fromParagraph: paragraph.joined(separator: "\n"), kind: .paragraph) {
                blocks.append(block)
            }
            paragraph = []
        }

        for raw in lines {
            let line = cleanAozora(raw)
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                continue
            }
            if let first = line.first, paragraphStarters.contains(first) { flush() }
            paragraph.append(line)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let last = trimmed.last, paragraphEnders.contains(last) { flush() }
        }
        flush()
        return Result(title: title, authors: authors,
                      chapters: blocks.isEmpty ? [] : [Chapter(title: nil, blocks: blocks)])
    }

    /// Removes Aozora Bunko ruby (`漢字《かんじ》`, `｜`) and editorial notes (`［＃…］`).
    public static func cleanAozora(_ line: String) -> String {
        var s = TextRules.replace(line, #"《[^》]*》"#, with: "")
        s = TextRules.replace(s, #"［＃[^］]*］"#, with: "")
        return s.replacingOccurrences(of: "｜", with: "")
    }
}
