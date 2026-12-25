import Foundation
import Testing
import UniformTypeIdentifiers
import ZIPFoundation
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct OfficeFileTests {
    private static let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    private func archive(_ parts: [(String, String)], isPacked: Bool = true) throws -> Data {
        let archive = try Archive(accessMode: .create)
        for (name, text) in parts {
            let contents = Data(text.utf8)
            try archive.addEntry(
                with: name, type: .file, uncompressedSize: Int64(contents.count), compressionMethod: isPacked ? .deflate : .none
            ) { position, size in contents.subdata(in: Int(position)..<Int(position) + size) }
        }
        return try #require(archive.data)
    }

    private func links(_ links: [(id: String, kind: String, target: String)]) -> String {
        let all = links.map { "<Relationship Id=\"\($0.id)\" Type=\"\(Self.relations)/\($0.kind)\" Target=\"\($0.target)\"/>" }
        return "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(all.joined())</Relationships>"
    }

    private func word(_ body: String, isPacked: Bool = true) throws -> Data {
        try archive([
            ("_rels/.rels", links([("rId1", "officeDocument", "word/document.xml")])),
            ("word/document.xml", "<w:document xmlns:w=\"w\" xmlns:mc=\"mc\"><w:body>\(body)</w:body></w:document>"),
            ("word/_rels/document.xml.rels", links([("rId1", "footnotes", "footnotes.xml"), ("rId2", "header", "header1.xml")])),
            ("word/footnotes.xml", "<w:footnotes xmlns:w=\"w\"><w:p><w:r><w:t>See the tide table</w:t></w:r></w:p></w:footnotes>"),
            ("word/header1.xml", "<w:hdr xmlns:w=\"w\"><w:p><w:r><w:t>Every page</w:t></w:r></w:p></w:hdr>"),
        ], isPacked: isPacked)
    }

    private func slides() throws -> Data {
        func slide(_ text: String, _ rest: String = "") -> String {
            """
            <p:sld xmlns:p="p" xmlns:a="a"><p:sp><p:nvPr><p:ph type="title"/></p:nvPr><a:p><a:r><a:t>\(text)</a:t></a:r></a:p></p:sp>\
            <p:sp><p:nvPr><p:ph type="ftr"/></p:nvPr><a:p><a:r><a:t>Confidential</a:t></a:r></a:p></p:sp>\(rest)</p:sld>
            """
        }
        return try archive([
            ("_rels/.rels", links([("rId1", "officeDocument", "/ppt/presentation.xml")])),
            ("ppt/presentation.xml", """
                <p:presentation xmlns:p="p" xmlns:r="\(Self.relations)"><p:sldIdLst><p:sldId id="256" r:id="rId3"/><p:sldId id="257" r:id="rId2"/>\
                </p:sldIdLst><p:extLst><p:sldId id="256"/></p:extLst></p:presentation>
                """),
            ("ppt/_rels/presentation.xml.rels", links([("rId2", "slide", "slides/slide1.xml"), ("rId3", "slide", "slides/slide2.xml")])),
            ("ppt/slides/slide1.xml", slide("Deltas form slowly")),
            ("ppt/slides/slide2.xml", slide("Rivers carry sediment")),
            ("ppt/slides/_rels/slide1.xml.rels", links([("rId1", "notesSlide", "../notesSlides/notesSlide1.xml")])),
            ("ppt/notesSlides/notesSlide1.xml", slide("Mention the harbour")),
        ])
    }

    private func sheets() throws -> Data {
        func sheet(_ rows: String) -> String { "<worksheet><sheetData>\(rows)</sheetData></worksheet>" }
        return try archive([
            ("_rels/.rels", links([("rId1", "officeDocument", "xl/workbook.xml")])),
            ("xl/workbook.xml", """
                <workbook xmlns:r="\(Self.relations)"><sheets><sheet name="Budget" sheetId="1" r:id="rId1"/>\
                <sheet name="Workings" sheetId="2" state="hidden" r:id="rId2"/><sheet name="Notes" sheetId="3" r:id="rId3"/></sheets></workbook>
                """),
            ("xl/_rels/workbook.xml.rels", links([
                ("rId1", "worksheet", "worksheets/sheet1.xml"), ("rId2", "worksheet", "worksheets/sheet2.xml"),
                ("rId3", "worksheet", "worksheets/sheet3.xml"), ("rId4", "sharedStrings", "sharedStrings.xml"), ("rId5", "styles", "styles.xml"),
            ])),
            ("xl/sharedStrings.xml", "<sst><si><t>Item</t></si><si><r><t>Ro</t></r><r><t>pe</t></r><rPh><t>reading</t></rPh></si></sst>"),
            ("xl/styles.xml", """
                <styleSheet><numFmts><numFmt numFmtId="164" formatCode="d mmm yyyy"/><numFmt numFmtId="165" formatCode="0.0 &quot;days&quot;"/></numFmts>\
                <cellStyleXfs><xf numFmtId="14"/></cellStyleXfs><cellXfs><xf numFmtId="0"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="22"/></cellXfs></styleSheet>
                """),
            ("xl/worksheets/sheet1.xml", sheet("""
                <row><c r="B2" t="s"><v>0</v></c><c r="XFD2" t="inlineStr"><is><t>Due</t></is></c></row><row><c r="B3"/></row>\
                <row><c r="B4" t="s"><v>1</v></c><c r="C4"><f>1+2</f><v>0.30000000000000004</v></c><c r="XFD4" s="1"><v>46090</v></c></row>\
                <row><c r="B5" t="e"><v>#N/A</v></c><c r="C5" s="2"><v>45</v></c><c r="XFD5" s="3"><v>46090.604166666664</v></c></row>
                """)),
            ("xl/worksheets/sheet2.xml", sheet("<row><c r=\"A1\"><v>99</v></c></row>")),
            ("xl/worksheets/sheet3.xml", sheet("<row><c t=\"str\"><v>Ask\nMai</v></c><c t=\"b\"><v>1</v></c></row>")),
        ])
    }

    private func write(_ data: Data, _ name: String, in directory: URL) throws -> URL {
        let file = directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: file)
        return file
    }

    private func read(_ data: Data, _ ending: String) throws -> [Int: String]? {
        let file = try write(data, "file.\(ending)", in: FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: file) }
        return FileText.read(file, type: try #require(UTType(filenameExtension: ending)))
    }

    @Test(arguments: [true, false]) func aWordFileIsReadInOrderWithItsTablesAndFootnotes(isPacked: Bool) throws {
        let body = """
            <w:p><w:pPr><w:tabs><w:tab w:val="left"/></w:tabs></w:pPr><w:r><w:t>Harbour</w:t></w:r><w:r><w:tab/><w:t>lease</w:t></w:r></w:p>\
            <w:p><w:pPr><w:numPr><w:numId w:val="3"/></w:numPr></w:pPr><w:r><w:t>Rent &amp; fees</w:t></w:r></w:p><w:p/>\
            <w:tbl><w:tr><w:tc><w:p><w:r><w:t>Rope</w:t></w:r></w:p><w:p><w:r><w:t>long</w:t></w:r></w:p></w:tc><w:tc><w:p/></w:tc>\
            <w:tc><w:p><w:r><w:t>12</w:t></w:r></w:p></w:tc></w:tr></w:tbl>\
            <w:p><w:r><w:delText>Gone</w:delText></w:r><mc:AlternateContent><mc:Choice><w:r><w:t>Once</w:t></w:r></mc:Choice>\
            <mc:Fallback><w:r><w:t>Twice</w:t></w:r></mc:Fallback></mc:AlternateContent></w:p>
            """
        #expect(try read(word(body, isPacked: isPacked), "docx") == [0: "Harbour\tlease\n- Rent & fees\nRope long\t\t12\nOnce\nSee the tide table"])
    }

    @Test func slidesKeepTheirOrderAndNotesWithoutRepeatedFooters() throws {
        #expect(try read(slides(), "pptx") == [0: "Rivers carry sediment", 1: "Deltas form slowly\nMention the harbour"])
    }

    @Test func sheetsShowWhatTheirCellsShow() throws {
        #expect(try read(sheets(), "xlsx") == [
            0: "Budget\nItem\t\tDue\nRope\t0.3\t2026-03-09\n\t45\t2026-03-09 14:30", 2: "Notes\nAsk Mai\tTRUE",
        ])
    }

    @Test func aLongFileStopsAtTheLimit() throws {
        let line = "<w:p><w:r><w:t>\(String(repeating: "tide ", count: 200))</w:t></w:r></w:p>"
        let text = try #require(try read(word(String(repeating: line, count: 600)), "docx")?[0])
        #expect(text.count == FileText.maxLength)
    }

    @Test func aDamagedFileHasNoText() throws {
        let whole = try sheets()
        #expect(try read(whole.prefix(whole.count / 2), "xlsx") == [:])
        #expect(try read(Data("not an archive".utf8), "docx") == [:])
        for place in stride(from: 0, to: whole.count, by: 7) {
            var broken = whole
            broken[place] ^= 0xFF
            #expect(try read(broken, "xlsx") != nil)
        }
    }

    @Test func aSearchFindsTheSlideInAFileThatCouldNotBeReadBefore() async throws {
        try await withLibrary { library, directory in
            try await FileImport.store(try write(slides(), "rivers.pptx", in: directory), in: library)
            let before = try #require(try await library.read { try UnreadFile.first($0, skipping: []) })
            try await library.save(ReadPages(next: 0, recognized: 0, isUnsupported: true), of: before)
            await library.startReading()
            #expect(try await eventually { try await library.search("harbour").first?.page == 1 })
        }
    }

    @Test func rowsBecomeTablesUnlessThereAreTooMany() throws {
        let sheet = try #require(UTType(filenameExtension: "xlsx")), deck = try #require(UTType(filenameExtension: "pptx"))
        #expect(ReadableFile.text(["Budget\nItem\tCost\nA|B\t3", "Notes"], type: sheet)
            == "Budget\n\n| Item | Cost |\n| --- | --- |\n| A\\|B | 3 |\n\n\nNotes")
        #expect(ReadableFile.text(["One", "Two\ta"], type: deck) == "One\n\n---\n\nTwo\ta")
        let long = Array(repeating: "a\tb", count: 1001).joined(separator: "\n")
        #expect(ReadableFile.text([long], type: sheet) == "```\n\(long)\n```")
        #expect(ReadableFile.text(["a\tb\nc\td"], type: .plainText) == "a\tb\nc\td")
    }
}
