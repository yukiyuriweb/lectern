import Foundation

/// The text rules shared by every format. See docs/text-processing.md.
public enum TextRules {
    // MARK: - Wide characters

    /// Japanese and other East Asian text, which is written without spaces between words.
    public static func isWide(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x2E80...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE4F).contains(v)
            || (0xFF00...0xFFEF).contains(v) || (0x20000...0x2FFFF).contains(v)
    }

    /// Joins lines that belong to one paragraph: no space between two wide characters, one space otherwise.
    public static func joinLines<S: Sequence>(_ lines: S) -> String where S.Element == String {
        var result = ""
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if let last = result.last, let first = line.first, !(isWide(last) && isWide(first)) {
                result += " "
            }
            result += line
        }
        return result
    }

    /// Splits on line breaks, joins the lines as above and collapses runs of whitespace into one space.
    public static func normalizeParagraph(_ text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        return collapseWhitespace(joinLines(lines))
    }

    public static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Sentences

    static let terminators: Set<Character> = ["。", "！", "？", "!", "?"]
    static let openBrackets: Set<Character> = ["「", "『", "（", "(", "【", "〔", "［", "["]
    static let closeBrackets: Set<Character> = ["」", "』", "）", ")", "】", "〕", "］", "]"]
    static let closeQuotes: Set<Character> = ["\"", "”", "’", "'", "»"]
    static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "e.g", "i.e", "a.m", "p.m", "no", "fig", "vol", "p", "pp",
    ]
    /// A sentence that has grown this long is split at its next terminator even inside brackets,
    /// so an unclosed bracket can't swallow a whole paragraph.
    static let bracketLimit = 200

    /// Splits a normalized paragraph into sentences.
    public static func splitSentences(_ paragraph: String) -> [String] {
        let chars = Array(paragraph)
        var sentences: [String] = []
        var current = ""
        var depth = 0

        func emit() {
            let s = current.trimmingCharacters(in: .whitespaces)
            if s.contains(where: { $0.isLetter || $0.isNumber }) { sentences.append(s) }
            current = ""
        }

        var i = 0
        while i < chars.count {
            let c = chars[i]
            current.append(c)
            if openBrackets.contains(c) {
                depth += 1
            } else if closeBrackets.contains(c) {
                depth = max(0, depth - 1)
            } else if isTerminator(chars, i) {
                // Take the rest of a run like "！？" or "...", and the brackets and quotes that close it.
                while i + 1 < chars.count {
                    let next = chars[i + 1]
                    if isTerminator(chars, i + 1) || next == "." || next == "．" || closeQuotes.contains(next) {
                        current.append(next)
                    } else if closeBrackets.contains(next) {
                        current.append(next)
                        depth = max(0, depth - 1)
                    } else {
                        break
                    }
                    i += 1
                }
                if depth == 0 || current.count >= bracketLimit {
                    depth = 0
                    emit()
                }
            }
            i += 1
        }
        emit()
        return sentences
    }

    static func isTerminator(_ chars: [Character], _ i: Int) -> Bool {
        let c = chars[i]
        if terminators.contains(c) { return true }
        if c == "．" {
            // A full-width period ends a sentence unless it is a decimal point between digits.
            let before = i > 0 ? chars[i - 1] : " ", after = i + 1 < chars.count ? chars[i + 1] : " "
            return !(before.isNumber && after.isNumber)
        }
        guard c == "." else { return false }
        // An ASCII period ends a sentence only before whitespace or the end (after any closing quotes),
        // and not after a known abbreviation or a single capital letter (an initial).
        var j = i + 1
        while j < chars.count, closeQuotes.contains(chars[j]) || closeBrackets.contains(chars[j]) || chars[j] == "." { j += 1 }
        guard j == chars.count || chars[j].isWhitespace else { return false }
        var k = i
        while k > 0, chars[k - 1].isLetter || chars[k - 1] == "." { k -= 1 }
        let word = String(chars[k..<i])
        if word.isEmpty { return true }
        if abbreviations.contains(word.lowercased()) { return false }
        if word.count == 1, word.first!.isUppercase, word.first!.isASCII { return false }
        return true
    }

    /// Joins sentences back into the paragraph shown in the reader.
    public static func separator(after sentence: String) -> String {
        guard let last = sentence.last else { return "" }
        return isWide(last) ? "" : " "
    }

    // MARK: - Language

    /// "ja" when at least a tenth of the first 2,000 characters are wide, "en" otherwise.
    public static func detectLanguage(_ chapters: [Chapter]) -> String {
        var total = 0, wide = 0
        outer: for chapter in chapters {
            for sentence in chapter.sentences {
                for c in sentence where !c.isWhitespace {
                    total += 1
                    if isWide(c) { wide += 1 }
                    if total >= 2000 { break outer }
                }
            }
        }
        return total > 0 && wide * 10 >= total ? "ja" : "en"
    }

    // MARK: - Helpers

    static func blocks(fromParagraph text: String, kind: Block.Kind) -> Block? {
        let sentences = splitSentences(normalizeParagraph(text))
        return sentences.isEmpty ? nil : Block(kind: kind, sentences: sentences)
    }

    static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
    ]

    /// Decodes named entities that Markdown and plain HTML commonly carry, and numeric ones.
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return replace(text, #"&(#x[0-9A-Fa-f]+|#[0-9]+|[A-Za-z]+);"#) { match in
            let body = String(match.dropFirst().dropLast())
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                return UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? match
            }
            if body.hasPrefix("#") {
                return UInt32(body.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) } ?? match
            }
            return entities[body] ?? match
        }
    }

    static func replace(_ text: String, _ pattern: String, options: NSRegularExpression.Options = [],
                        _ transform: (String) -> String) -> String {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += transform(ns.substring(with: match.range))
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    static func replace(_ text: String, _ pattern: String, with template: String,
                        options: NSRegularExpression.Options = []) -> String {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                              withTemplate: template)
    }

    static func firstMatch(_ text: String, _ pattern: String) -> [String?]? {
        let regex = try! NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) }
    }
}
