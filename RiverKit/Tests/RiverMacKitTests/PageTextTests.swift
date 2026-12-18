import RiverCore
import RiverMacKit
import Testing

struct PageTextTests {
    private func text(_ role: String, _ value: String) -> PageNode {
        PageNode(role: role, text: value)
    }

    private func group(_ children: PageNode..., subrole: String? = nil) -> PageNode {
        PageNode(role: "AXGroup", subrole: subrole, children: children)
    }

    @Test func inlineTextJoinsAndBlocksBreak() {
        let page = group(
            group(text("AXStaticText", "To view keyboard shortcuts, press question mark")),
            group(text("AXStaticText", "View"), text("AXStaticText", "keyboard shortcuts"))
        )
        #expect(PageText.text(from: page) == "To view keyboard shortcuts, press question mark\nView keyboard shortcuts")
    }

    @Test func headingsGetTheirOwnLine() {
        let page = group(text("AXStaticText", "Before"), text("AXHeading", "Title"), text("AXStaticText", "After"))
        #expect(PageText.text(from: page) == "Before\nTitle\nAfter")
    }

    @Test func navigationAndControlsAreSkipped() {
        let page = group(
            group(text("AXStaticText", "Home"), text("AXStaticText", "Explore"), subrole: "AXLandmarkNavigation"),
            group(text("AXStaticText", "The post")),
            PageNode(role: "AXButton", text: "Reply"),
            PageNode(role: "AXImage", text: "avatar")
        )
        #expect(PageText.text(from: page) == "The post")
    }

    @Test func emptyContainersAddNothingAndRepeatsCollapse() {
        let page = group(group(), group(text("AXStaticText", "Same")), group(text("AXStaticText", "Same")))
        #expect(PageText.text(from: page) == "Same")
    }

    @Test func headingWithoutTextUsesItsChildren() {
        let page = PageNode(role: "AXHeading", children: [text("AXStaticText", "Inner title")])
        #expect(PageText.text(from: page) == "Inner title")
    }

    @Test func cleanRemovesPlaceholdersAndBlankLines() {
        let raw = "Home\u{FFFC}Explore\u{FFFC}\u{FFFC}\n\n  What’s   happening?  \n"
        #expect(PageText.clean(raw) == "Home\nExplore\nWhat’s happening?")
    }

    @Test func aTablesCellsAreReadOnce() {
        func cell(_ value: String) -> PageNode {
            PageNode(role: "AXCell", children: [text("AXStaticText", value)])
        }
        let table = PageNode(role: "AXTable", children: [
            PageNode(role: "AXRow", children: [cell("first"), cell("second")]),
            PageNode(role: "AXColumn", children: [cell("first")]), PageNode(role: "AXColumn", children: [cell("second")]),
            group(cell("first"), cell("second")),
        ])
        #expect(PageText.text(from: group(table)) == "first\nsecond")
    }
}
