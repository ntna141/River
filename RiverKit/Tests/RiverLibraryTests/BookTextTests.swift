import Foundation
import Testing
@testable import RiverLibrary

@Suite struct BookTextTests {
    private func book(_ chapters: [(name: String, details: String, body: String)], order: [String], locked: [String] = []) throws -> Data {
        let items = chapters.map { "<item id=\"\($0.name)\" href=\"text/\($0.name)%201.xhtml\" media-type=\"application/xhtml+xml\" \($0.details)/>" }
        let package = "<package><manifest>\(items.joined())<item id=\"map\" href=\"map.svg\" media-type=\"image/svg+xml\"/></manifest>"
            + "<spine>\(order.map { "<itemref idref=\"\($0)\"/>" }.joined())</spine></package>"
        let locks = locked.map { "<e:EncryptedData><e:CipherData><e:CipherReference URI=\"\($0)\"/></e:CipherData></e:EncryptedData>" }.joined()
        return try zipped([
            ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path=\"OEBPS/book.opf\"/></rootfiles></container>".utf8)),
            ("META-INF/encryption.xml", Data("<encryption xmlns:e=\"http://www.w3.org/2001/04/xmlenc#\">\(locks)</encryption>".utf8)),
            ("OEBPS/book.opf", Data(package.utf8)),
            ("OEBPS/map.svg", Data("<svg><text>map words</text></svg>".utf8)),
        ] + chapters.map { ("OEBPS/text/\($0.name) 1.xhtml", Data($0.body.utf8)) })
    }

    private func read(_ data: Data) throws -> [Int: String]? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        return FileText.read(file, type: .epub)
    }

    @Test func chaptersAreReadInTheOrderOfTheBook() throws {
        let data = try book([
            ("two", "", "<html><body><p>Second</p></body></html>"),
            ("list", "properties=\"nav\"", "<html><body><p>Contents</p></body></html>"),
            ("one", "", "<html><body><p>First</p></body></html>"),
            ("spare", "", "<html><body><p>Not in the book</p></body></html>"),
        ], order: ["list", "one", "map", "gone", "two"])
        #expect(try read(data) == [0: "First", 1: "Second"])
    }

    @Test func aLockedChapterIsLeftOut() throws {
        let data = try book([("one", "", "<p>Open</p>"), ("two", "", "<p>x9$k</p>")], order: ["one", "two"], locked: ["OEBPS/text/two%201.xhtml", "OEBPS/font.otf"])
        #expect(try read(data) == [0: "Open"])
    }

    @Test(arguments: [
        ("<html><head><title/><style>p {}</style></head><body><h1>One</h1><p>It <i>was</i>\n   dark.</p></body></html>", "One\nIt was dark."),
        ("<!DOCTYPE html><p>a&nbsp;b &rsquo;c&#8212;d &amp; <a id=\"x\"/>e</p><script src=\"x\"/><p>after</p>", "a b ’c—d & e\nafter"),
        ("<p>never closed<p>next <b>one</p><p>last</p>", "never closed\nnext one\nlast"),
        ("<p>line<br/>break</p><div>loose <span>words</span><p>inside</p>tail</div>", "line\nbreak\nloose words\ninside\ntail"),
        ("<ul><li>tea</li><li><p>milk</p><p>cold</p></li><li></li></ul><p>end</p>", "- tea\n- milk\ncold\nend"),
        ("<table><tr><th>Item</th><th>Cost</th></tr><tr><td><b>Tea</b></td><td>3</td></tr></table>", "Item\tCost\nTea\t3"),
        ("<pre>  if a {\n    b\n  }\n</pre><p>so</p>", "  if a {\n    b\n  }\nso"),
        ("<p><ruby>川<rt>かわ</rt></ruby> café</p><!-- hidden --><svg><text>drawn</text></svg>", "川 café"),
        ("", ""),
    ]) func aPageBecomesPlainLines(_ page: String, _ text: String) {
        #expect(BookProse.text(of: Data(page.utf8)) == text)
        #expect(BookProse.text(of: Data([0xFF, 0xFE]) + page.data(using: .utf16LittleEndian)!) == text)
    }

    @Test func aPageInAnOlderEncodingIsRead() {
        let page = "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=iso-8859-1\"/></head><body><p>café</p></body></html>"
        #expect(BookProse.text(of: page.data(using: .isoLatin1)!) == "café")
    }

    @Test func onlyAsMuchAsAllowedIsRead() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: file) }
        try book([("one", "", "<p>12345</p>"), ("two", "", "<p>67890</p>"), ("three", "", "<p>x</p>")], order: ["one", "two", "three"]).write(to: file)
        #expect(BookFile(file)?.pages(upTo: 8) == ["12345", "678"])
    }

    @Test func aDamagedBookNeverStopsReading() throws {
        let whole = try book([("one", "", "<p>First</p>")], order: ["one"])
        #expect(try read(Data("not a book".utf8)) == [:])
        for place in stride(from: 0, to: whole.count, by: 7) {
            var broken = whole
            broken[place] ^= 0xFF
            #expect(try read(broken) != nil)
        }
    }

    @Test func aBookAddedBeforeBooksCouldBeReadIsFoundByItsWords() async throws {
        try await withLibrary { library, directory in
            let file = directory.appendingPathComponent("rivers.epub")
            try book([("one", "", "<p>First</p>"), ("two", "", "<p>The harbour at night</p>")], order: ["one", "two"]).write(to: file)
            let item = try await FileImport.store(file, in: library)
            let before = try #require(try await library.read { try UnreadFile.first($0, skipping: []) })
            try await library.save(ReadPages(next: 0, recognized: 0, isUnsupported: true), of: before)
            #expect(try await library.searchText("harbour").isEmpty)
            await library.startReading()
            #expect(try await eventually { try await library.searchText("harbour").first?.id == item })
        }
    }
}
