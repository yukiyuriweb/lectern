import Foundation
import Testing
@testable import LecternCore

/// Read mode for Markdown: one HTML page per chapter, split where the parser splits chapters.
struct MarkdownPagesTests {
    /// The page's text as the web view would match it: tags and whitespace removed, entities decoded.
    static func text(_ html: String) -> String {
        var s = TextRules.replace(html, #"<(rt|rp|style|head)\b[^>]*>.*?</\1>"#, with: "", options: [.dotMatchesLineSeparators])
        s = TextRules.replace(s, #"<[^>]+>"#, with: "")
        return ReadingSync.normalize(TextRules.decodeEntities(s))
    }

    @Test(arguments: ["markdown-structure", "markdown-title"])
    func pagesMatchFixtureChapters(_ name: String) throws {
        let data = try Data(contentsOf: FixtureTests.directory.appending(path: "\(name).json"))
        let input = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])["input"] as! String
        let chapters = MarkdownParser.parse(input).chapters
        let pages = MarkdownPages(text: input, directory: URL(filePath: "/tmp"))
        #expect(pages.spine.count == chapters.count)
        for (page, chapter) in zip(pages.spine, chapters) {
            let html = try String(decoding: pages.resource(at: EPUBPackage.url(forEntry: page)).data, as: UTF8.self)
            let pageText = Self.text(html)
            // Every sentence read aloud starts on the chapter's page. (The page also shows what isn't
            // read, such as footnote numbers and URLs, so whole sentences may differ, as ReadingSync allows.)
            for sentence in chapter.sentences {
                #expect(pageText.contains(String(ReadingSync.normalize(sentence).prefix(6))), "\(sentence)")
            }
        }
    }

    @Test func splitsAtTopHeadingsOutsideCode() {
        let source = """
        ---
        title: Book
        ---

        ![cover](images/cover.png)

        # One

        Text.

        ```
        # not a heading
        ```

        ### Sub

        More.

        ## Two

        End.
        """
        let pages = MarkdownPages(text: source, directory: URL(filePath: "/tmp"))
        #expect(MarkdownParser.parse(source).chapters.count == 2)
        #expect(pages.spine.count == 2)
        // The cover before the first heading has no text, so it has no chapter: it goes on the first page.
        let first = pages.html(0)
        #expect(first.contains(#"<img src="images/cover.png" alt="cover">"#))
        #expect(first.contains("<h1>One</h1>"))
        #expect(first.contains("<pre><code># not a heading\n</code></pre>"))
        #expect(first.contains("<h3>Sub</h3>"))
        #expect(!first.contains("Two"))
        #expect(pages.html(1).contains("<h2>Two</h2>"))
    }

    @Test func blocks() {
        let html = MarkdownPages.render("""
        A *b* **c** `d<e>` [f](https://x.org/) ~~g~~ 漢字<ruby>猫<rt>ねこ</rt></ruby>。
        日本語の
        行。

        > quoted
        > text

        - one
        - two
          - nested
        1. first

        | a | b |
        |:--|--:|
        | 1 | 2 |

        ---

        Note[^1].

        [^1]: The note.
        """)
        #expect(html.contains(#"<p>A <em>b</em> <strong>c</strong> <code>d&lt;e&gt;</code> <a href="https://x.org/">f</a> <del>g</del> 漢字<ruby>猫<rt>ねこ</rt></ruby>。"#))
        // Lines of Japanese join without a space, as the parser joins them.
        #expect(html.contains("日本語の行。</p>"))
        #expect(html.contains("<blockquote>\n<p>quoted text</p>\n</blockquote>"))
        #expect(html.contains("<ul>\n<li>one</li>\n<li>two\n<ul>\n<li>nested</li>\n</ul>\n</li>\n</ul>"))
        #expect(html.contains("<ol>\n<li>first</li>\n</ol>"))
        #expect(html.contains(#"<th style="text-align: left">a</th><th style="text-align: right">b</th>"#))
        #expect(html.contains("<td style=\"text-align: left\">1</td>"))
        #expect(html.contains("<hr>"))
        #expect(html.contains(##"Note<sup><a href="#fn-1">1</a></sup>."##))
        #expect(html.contains(#"<p class="footnote" id="fn-1"><sup>1</sup> The note.</p>"#))
    }

    @Test func imagesComeFromTheFilesFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appending(path: "assets"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("png".utf8).write(to: dir.appending(path: "assets/fig.png"))
        let pages = MarkdownPages(text: "# A\n\n![](assets/fig.png)\n", directory: dir)
        let image = try pages.resource(at: EPUBPackage.url(forEntry: "assets/fig.png"))
        #expect(image.data == Data("png".utf8))
        #expect(image.mimeType == "image/png")
        #expect(throws: (any Error).self) { try pages.resource(at: EPUBPackage.url(forEntry: "missing.png")) }
    }

    @Test func bookParserRecordsPages() throws {
        let book = try BookParser.parse(data: Data("# A\n\nOne.\n\n# B\n\nTwo.\n".utf8), filename: "x.md")
        #expect(book.content.chapters.map(\.source) == ["lectern-page-0.html", "lectern-page-1.html"])
    }
}
