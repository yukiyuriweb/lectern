import Foundation

/// Keeps reading mode, which shows the book's own pages, and the reader, which counts sentences,
/// at the same place. Page text and parsed sentences are compared with all whitespace removed,
/// since the parser joins lines and collapses spaces; the page skips ruby readings as the parser does.
public enum ReadingSync {
    /// How much of a sentence the page searches for.
    public static let locatorLength = 32
    /// Snippet lengths tried in turn, longest first, when matching page text.
    static let snippetLengths = [32, 20, 12, 6]

    /// Where to find a sentence on the page: the first characters of its whitespace-free text, the
    /// number of times those characters occur earlier in the chapter, and the length to highlight
    /// in UTF-16 units (as JavaScript counts).
    public struct Locator: Equatable, Sendable {
        public var text: String
        public var occurrence: Int
        public var length: Int
    }

    public static func normalize(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.map(Character.init))
    }

    /// The sentence that a run of page text starts in. For the top of the visible page
    /// (`startingNext`), a sentence whose start has scrolled away gives way to the next one; for a
    /// click, the sentence clicked is the one.
    public static func sentence(atText text: String, in chapter: Chapter, startingNext: Bool = true) -> Int? {
        let snippet = normalize(text)
        guard !snippet.isEmpty else { return nil }
        let (joined, starts) = index(chapter)
        let lengths = Set(snippetLengths.map { min($0, snippet.count) }).sorted(by: >)
        for length in lengths where length >= min(6, snippet.count) {
            guard let range = joined.range(of: String(snippet.prefix(length)), options: .literal) else { continue }
            let offset = joined.utf16.distance(from: joined.startIndex, to: range.lowerBound)
            let sentence = (starts.lastIndex { $0 <= offset }) ?? 0
            // The top line began with the end of a sentence whose start has scrolled away: the
            // position is the next sentence, if it starts in the text the page sent.
            if startingNext, offset > starts[sentence], sentence + 1 < starts.count, starts[sentence + 1] - offset < snippet.utf16.count {
                return sentence + 1
            }
            return sentence
        }
        return nil
    }

    public static func locator(sentence: Int, in chapter: Chapter) -> Locator? {
        let sentences = chapter.sentences
        guard sentences.indices.contains(sentence) else { return nil }
        let normalized = normalize(sentences[sentence])
        guard !normalized.isEmpty else { return nil }
        let text = String(normalized.prefix(locatorLength))
        let (joined, starts) = index(chapter)
        let utf16 = Array(joined.utf16), needle = Array(text.utf16)
        var occurrence = 0
        var i = 0
        while i < starts[sentence] {
            if i + needle.count <= utf16.count, utf16[i ..< i + needle.count].elementsEqual(needle) { occurrence += 1 }
            i += 1
        }
        return Locator(text: text, occurrence: occurrence, length: normalized.utf16.count)
    }

    /// The chapter's sentences joined without whitespace, and where each starts in UTF-16 units.
    private static func index(_ chapter: Chapter) -> (String, [Int]) {
        var joined = ""
        var starts: [Int] = []
        var offset = 0
        for sentence in chapter.sentences {
            let normalized = normalize(sentence)
            starts.append(offset)
            joined += normalized
            offset += normalized.utf16.count
        }
        return (joined, starts)
    }
}
