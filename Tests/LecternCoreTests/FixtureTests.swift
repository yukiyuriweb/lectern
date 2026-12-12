import Foundation
import Testing
@testable import LecternCore

/// Runs every case in Fixtures/text-processing. Other implementations of Lectern (e.g. an Android
/// app) run the same files, so that reading positions mean the same sentence everywhere.
struct FixtureTests {
    struct Fixture: Decodable {
        struct Expected: Decodable {
            var title: String?
            var authors: [String]?
            var chapters: [Chapter]?
            var blocks: [Block]?
        }

        var format: String
        var input: String
        var expected: Expected
    }

    static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Fixtures/text-processing")

    static let names: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        .filter { $0.hasSuffix(".json") }.sorted()

    @Test func fixturesExist() {
        #expect(!Self.names.isEmpty)
    }

    @Test(arguments: names)
    func fixture(_ name: String) throws {
        let data = try Data(contentsOf: Self.directory.appending(path: name))
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        let expected = fixture.expected

        switch fixture.format {
        case "markdown":
            let result = MarkdownParser.parse(fixture.input)
            #expect(result.title == expected.title)
            #expect(result.authors == (expected.authors ?? []))
            #expect(result.chapters == expected.chapters)
        case "text":
            let result = PlainTextParser.parse(fixture.input)
            #expect(result.title == expected.title)
            #expect(result.authors == (expected.authors ?? []))
            #expect(result.chapters == expected.chapters)
        case "xhtml":
            let blocks = try EPUBParser.blocks(fromXHTML: Data(fixture.input.utf8))
            #expect(blocks == expected.blocks)
        default:
            Issue.record("Unknown format \(fixture.format)")
        }
    }

    @Test func languageDetection() {
        let ja = [Chapter(title: nil, blocks: [Block(kind: .paragraph, sentences: ["これは日本語の文です。"])])]
        let en = [Chapter(title: nil, blocks: [Block(kind: .paragraph, sentences: ["This is English."])])]
        #expect(TextRules.detectLanguage(ja) == "ja")
        #expect(TextRules.detectLanguage(en) == "en")
    }

    @Test func decodesShiftJIS() throws {
        let data = try #require("日本語のテキスト".data(using: .shiftJIS))
        #expect(BookParser.decode(data) == "日本語のテキスト")
    }
}
