import Foundation
import Testing
@testable import LecternCore

/// Read mode for plain text: pages made from the parsed chapters.
struct ContentPagesTests {
    @Test func pagesHoldTheParsedText() throws {
        let content = BookContent(title: "T", authors: [], language: "ja", chapters: [
            Chapter(title: "一", blocks: [
                Block(kind: .heading, sentences: ["第一章"]),
                Block(kind: .paragraph, sentences: ["吾輩は猫である。", "名前はまだ無い。"]),
                Block(kind: .paragraph, sentences: ["It is <b>bold</b> & big.", "Yes."]),
            ]),
            Chapter(title: nil, blocks: [Block(kind: .paragraph, sentences: ["二。"])]),
        ])
        let pages = ContentPages(content: content)
        #expect(pages.spine == ["lectern-page-0.html", "lectern-page-1.html"])
        let page = try String(decoding: pages.resource(at: EPUBPackage.url(forEntry: pages.spine[0])).data, as: UTF8.self)
        #expect(page.contains("<h2>第一章</h2>"))
        #expect(page.contains("<p>吾輩は猫である。名前はまだ無い。</p>"))
        #expect(page.contains("<p>It is &lt;b&gt;bold&lt;/b&gt; &amp; big. Yes.</p>"))
        #expect(throws: (any Error).self) { try pages.resource(at: EPUBPackage.url(forEntry: "other.png")) }
    }

    @Test func bookParserRecordsPagesForText() throws {
        let book = try BookParser.parse(data: Data("吾輩は猫である。\n\n名前はまだ無い。\n".utf8), filename: "neko.txt")
        #expect(book.content.chapters.map(\.source) == ["lectern-page-0.html"])
    }
}
