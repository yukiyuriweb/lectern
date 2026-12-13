import Foundation
import Testing
@testable import LecternCore

/// Reading mode and the reader share one position: page text is matched against the chapter's sentences.
struct ReadingSyncTests {
    static let chapter = Chapter(title: "一", blocks: [
        Block(kind: .heading, sentences: ["第一章"]),
        Block(kind: .paragraph, sentences: ["吾輩は猫である。", "名前はまだ無い。"]),
        Block(kind: .code, sentences: []),
        Block(kind: .paragraph, sentences: ["どこで生れたかとんと見当がつかぬ。", "名前はまだ無い。"]),
        Block(kind: .paragraph, sentences: ["It was a dark and stormy night.", "The rain fell."]),
    ])

    @Test func findsTheSentenceThatPageTextStartsIn() {
        // The top of the page, as text without the ruby readings; whitespace differs from the parsed text.
        #expect(ReadingSync.sentence(atText: "第一章\n  吾輩は猫である。", in: Self.chapter) == 0)
        #expect(ReadingSync.sentence(atText: "名前はまだ無い。どこで生れたか", in: Self.chapter) == 2)
        #expect(ReadingSync.sentence(atText: "どこで生れたかとんと見当がつかぬ。", in: Self.chapter) == 3)
        // The top line can start with the end of a sentence: the next one, which starts on that line, is the position.
        #expect(ReadingSync.sentence(atText: "とんと見当がつかぬ。名前は", in: Self.chapter) == 4)
        // Unless the sentence it starts in goes on past the text the page sent.
        #expect(ReadingSync.sentence(atText: "とんと見当が", in: Self.chapter) == 3)
        #expect(ReadingSync.sentence(atText: "It was a dark   and stormy\nnight.", in: Self.chapter) == 5)
    }

    @Test func clickedTextStartsInItsOwnSentence() {
        // A click lands inside a sentence: reading starts at that sentence, even if the next starts soon after.
        #expect(ReadingSync.sentence(atText: "とんと見当がつかぬ。名前は", in: Self.chapter, startingNext: false) == 3)
        #expect(ReadingSync.sentence(atText: "名前はまだ無い。どこで", in: Self.chapter, startingNext: false) == 2)
    }

    @Test func fallsBackToShorterSnippets() {
        // Text the parser dropped (a figure caption it did not keep, say) after the start still matches.
        #expect(ReadingSync.sentence(atText: "The rain fell. [Figure 3: a storm]", in: Self.chapter) == 6)
    }

    @Test func noMatch() {
        #expect(ReadingSync.sentence(atText: "まったく別の本の文章です。", in: Self.chapter) == nil)
        #expect(ReadingSync.sentence(atText: "  ", in: Self.chapter) == nil)
    }

    @Test func locatorCountsEarlierOccurrences() throws {
        let first = try #require(ReadingSync.locator(sentence: 2, in: Self.chapter))
        #expect(first.text == "名前はまだ無い。")
        #expect(first.occurrence == 0)
        #expect(first.length == 8)
        let second = try #require(ReadingSync.locator(sentence: 4, in: Self.chapter))
        #expect(second.text == "名前はまだ無い。")
        #expect(second.occurrence == 1)
        let english = try #require(ReadingSync.locator(sentence: 5, in: Self.chapter))
        #expect(english.text == "Itwasadarkandstormynight.")
        #expect(english.length == 25)
        #expect(ReadingSync.locator(sentence: 99, in: Self.chapter) == nil)
    }

    @Test func locatorPrefixIsCapped() throws {
        let long = String(repeating: "あいうえお", count: 20) + "。"
        let chapter = Chapter(title: nil, blocks: [Block(kind: .paragraph, sentences: [long])])
        let locator = try #require(ReadingSync.locator(sentence: 0, in: chapter))
        #expect(locator.text.count == ReadingSync.locatorLength)
        #expect(locator.length == long.utf16.count)
    }

    @Test func epubChaptersRecordTheirDocument() throws {
        let epub = TestEPUB.make(documents: [
            ("cover.xhtml", #"<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="c.jpg"/></body></html>"#),
            ("text/one.xhtml", #"<html xmlns="http://www.w3.org/1999/xhtml"><body><p>One.</p></body></html>"#),
            ("text/two.xhtml", #"<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Two.</p></body></html>"#),
        ])
        let book = try EPUBParser.parse(data: epub, fallbackTitle: "Test")
        // The cover has no text, so it is not a chapter, but reading mode still shows it.
        #expect(book.content.chapters.map(\.source) == ["OEBPS/text/one.xhtml", "OEBPS/text/two.xhtml"])
        let package = try EPUBPackage(data: epub)
        #expect(package.spine == ["OEBPS/cover.xhtml", "OEBPS/text/one.xhtml", "OEBPS/text/two.xhtml"])
        #expect(package.title == "Test")
        #expect(package.authors == ["A. Writer"])
        #expect(package.cover == "OEBPS/c.jpg")
        #expect(book.cover == Data("jpeg".utf8))
        let resource = try package.resource(at: EPUBPackage.url(forEntry: "OEBPS/text/two.xhtml"))
        #expect(resource.mimeType == "application/xhtml+xml")
        #expect(String(decoding: resource.data, as: UTF8.self).contains("Two."))
    }
}

/// Builds a minimal EPUB as an uncompressed ZIP (the reader doesn't check CRCs).
enum TestEPUB {
    static func make(documents: [(String, String)]) -> Data {
        let items = documents.enumerated().map { i, doc in
            #"<item id="d\#(i)" href="\#(doc.0)" media-type="application/xhtml+xml"/>"#
        }.joined() + #"<item id="c" href="c.jpg" media-type="image/jpeg" properties="cover-image"/>"#
        let refs = documents.indices.map { #"<itemref idref="d\#($0)"/>"# }.joined()
        let opf = """
        <?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0">\
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Test</dc:title><dc:creator>A. Writer</dc:creator><dc:language>en</dc:language></metadata>\
        <manifest>\(items)</manifest><spine>\(refs)</spine></package>
        """
        let container = """
        <?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">\
        <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """
        var files = [("mimetype", "application/epub+zip"), ("META-INF/container.xml", container), ("OEBPS/content.opf", opf)]
        files += documents.map { ("OEBPS/" + $0.0, $0.1) } + [("OEBPS/c.jpg", "jpeg")]
        return zip(files.map { ($0.0, Data($0.1.utf8)) })
    }

    static func zip(_ files: [(String, Data)]) -> Data {
        var out = Data(), central = Data()
        func u16(_ v: Int, _ d: inout Data) { d.append(contentsOf: [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)]) }
        func u32(_ v: Int, _ d: inout Data) { u16(v & 0xffff, &d); u16(v >> 16 & 0xffff, &d) }
        for (name, data) in files {
            let offset = out.count, nameBytes = Data(name.utf8)
            u32(0x0403_4b50, &out); u16(20, &out); u16(0, &out); u16(0, &out); u32(0, &out); u32(0, &out)
            u32(data.count, &out); u32(data.count, &out); u16(nameBytes.count, &out); u16(0, &out)
            out += nameBytes + data
            u32(0x0201_4b50, &central); u16(20, &central); u16(20, &central); u16(0, &central); u16(0, &central)
            u32(0, &central); u32(0, &central); u32(data.count, &central); u32(data.count, &central)
            u16(nameBytes.count, &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
            u32(0, &central); u32(offset, &central)
            central += nameBytes
        }
        let centralOffset = out.count
        out += central
        u32(0x0605_4b50, &out); u16(0, &out); u16(0, &out); u16(files.count, &out); u16(files.count, &out)
        u32(central.count, &out); u32(centralOffset, &out); u16(0, &out)
        return out
    }
}
