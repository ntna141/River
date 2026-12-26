import RiverUI
import Testing

struct NoteBlocksTests {
    private func kinds(_ note: String) -> [NoteBlock.Kind] {
        NoteBlock.blocks(of: note).map(\.kind)
    }

    @Test func aMarkdownNoteIsCutIntoItsParts() {
        let blocks = NoteBlock.blocks(of: """
            # Sourdough

            Bread made by **fermenting** dough.

            ## History
            > An old saying
            - flour
              - rye
            2. water
            ---
            ![A loaf](image-1.png)
            ![Remote](https://example.com/loaf.gif "A loaf")
            [![Linked](image-2.jpeg)](https://example.com/file)
            """)
        #expect(blocks.map(\.kind) == [
            .heading(level: 1), .paragraph, .heading(level: 2), .quote, .item(marker: "•", depth: 0), .item(marker: "•", depth: 1),
            .item(marker: "2.", depth: 0), .rule, .image(file: "image-1.png"), .image(file: "https://example.com/loaf.gif"),
            .image(file: "image-2.jpeg"),
        ])
        #expect(blocks.map(\.text) == [
            "Sourdough", "Bread made by **fermenting** dough.", "History", "An old saying", "flour", "rye", "water", "", "A loaf", "Remote",
            "Linked",
        ])
        #expect(blocks.map(\.id) == Array(0..<11))
    }

    @Test func checklistsShowTheirBoxes() {
        let blocks = NoteBlock.blocks(of: "- [ ] milk\n- [x] eggs\n- [link](https://example.com)")
        #expect(blocks.map(\.kind) == [.item(marker: "☐", depth: 0), .item(marker: "☑", depth: 0), .item(marker: "•", depth: 0)])
        #expect(blocks.map(\.text) == ["milk", "eggs", "[link](https://example.com)"])
        #expect(Plain.text("- [ ] milk\n- [x] eggs\n- bread") == "☐ milk ☑ eggs bread")
    }

    @Test func tablesReadAsWordsInAPreview() {
        #expect(Plain.text("| Place | Price |\n| :--- | ---: |\n| **Cabin** | $140 |\n|  |  |") == "Place  Price Cabin  $140")
    }

    @Test func codeIsKeptAsWrittenEvenWhenItLooksLikeMarkdown() {
        let blocks = NoteBlock.blocks(of: "Run this:\n```swift\n# not a heading\n\n  let x = 1\n```\nDone")
        #expect(blocks.map(\.kind) == [.paragraph, .code, .paragraph])
        #expect(blocks[1].text == "# not a heading\n\n  let x = 1")
        #expect(kinds("```\nnever closed") == [.code])
    }

    @Test(arguments: ["  ", "    ", "\t"])
    func itemsNestOneLevelPerIndentHoweverWideItIs(_ indent: String) {
        func depths(_ note: String) -> [Int] {
            kinds(note).compactMap { if case .item(_, let depth) = $0 { depth } else { nil } }
        }
        #expect(depths("* a\n\(indent)* b\n\(indent)\(indent)* c\n\(indent)* d\n* e") == [0, 1, 2, 1, 0])
        #expect(depths("* a\n\(indent)* b\n\nText\n\n* c") == [0, 1, 0])
    }

    @Test func aPlainNoteIsOneParagraphPerLine() {
        #expect(NoteBlock.blocks(of: "milk\neggs\n\n#hashtag and 3 * 4").map(\.text) == ["milk", "eggs", "#hashtag and 3 * 4"])
        #expect(kinds("milk\neggs\n\n#hashtag and 3 * 4") == [.paragraph, .paragraph, .paragraph])
        #expect(NoteBlock.blocks(of: "").isEmpty)
    }

    @Test func markdownTablesBecomeTableBlocks() {
        let blocks = NoteBlock.blocks(of: """
            Summary
            | Name | Score | Note |
            | :--- | :---: | ---: |
            | **Ada** | 10 | a \\| b |
            | Bob |

            After
            """)
        #expect(blocks.count == 3)
        #expect(blocks[0].kind == .paragraph)
        #expect(blocks[2].kind == .paragraph)
        #expect(blocks[1].kind == .table(NoteTable(
            headers: ["Name", "Score", "Note"],
            alignments: [.leading, .center, .trailing],
            rows: [["**Ada**", "10", "a | b"], ["Bob", "", ""]]
        )))
        #expect(blocks[1].text == "Name Score Note **Ada** 10 a | b Bob")
    }
}
