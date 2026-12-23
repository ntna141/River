import RiverLibrary
import Testing

struct TitledTests {
    @Test func theTitleIsTheLeadingHeading() {
        #expect(Titled("# Attention\n\nThe dominant models") == Titled(title: "Attention", body: "The dominant models"))
        #expect(Titled("# Attention\nThe dominant models") == Titled(title: "Attention", body: "The dominant models"))
        #expect(Titled("# Attention") == Titled(title: "Attention", body: ""))
        #expect(Titled("#") == Titled(title: "", body: ""))
    }

    @Test func textWithoutALeadingHeadingHasNoTitle() {
        #expect(Titled("The dominant models\n\n# Later") == Titled(title: "", body: "The dominant models\n\n# Later"))
        #expect(Titled("## Smaller\n\nwords") == Titled(title: "", body: "## Smaller\n\nwords"))
        #expect(Titled("#tag") == Titled(title: "", body: "#tag"))
        #expect(Titled("") == Titled(title: "", body: ""))
    }

    @Test func theTitleIsWrittenAsTheFirstLine() {
        #expect(Titled(title: "Attention", body: "The dominant models").text == "# Attention\n\nThe dominant models")
        #expect(Titled(title: "Attention", body: "").text == "# Attention")
        #expect(Titled(title: "Attention\nIs All", body: "").text == "# Attention Is All")
    }

    @Test func aBlankTitleLeavesTheBodyAsItIs() {
        #expect(Titled(title: "", body: "The dominant models").text == "The dominant models")
        #expect(Titled(title: "", body: "").text == "")
    }

    @Test func aBlankTitleStillKeepsABodyHeadingOutOfTheTitle() {
        let note = Titled(title: "", body: "# Later\n\nwords")
        #expect(note.text == "# \n\n# Later\n\nwords")
        #expect(Titled(note.text) == note)
    }

    @Test(arguments: [
        Titled(title: "Attention ", body: "\nThe dominant models\n"),
        Titled(title: "", body: "\n\nwords"),
        Titled(title: "", body: "#"),
        Titled(title: " ", body: "# "),
        Titled(title: "A", body: "\n"),
    ])
    func whatIsTypedComesBackUnchanged(note: Titled) {
        #expect(Titled(note.text) == note)
    }

    @Test func cleanTitleStripsSiteSuffixesAndTrailingLinks() {
        #expect(Titled.cleanTitle("How we built Duo · duplexio") == "How we built Duo")
        #expect(Titled.cleanTitle("AI is Now Smarter than Me | the singularity is nearer") == "AI is Now Smarter than Me")
        #expect(Titled.cleanTitle("Spark – Figma") == "Spark")
        #expect(Titled.cleanTitle("Cinema Scene on X: \"When Oldboy\" https://t.co/abc / X") == "Cinema Scene on X: \"When Oldboy\"")
        #expect(Titled.cleanTitle("Agents window: OAuth fails · Issue #350627 · microsoft/vscode") == "Agents window: OAuth fails")
    }

    @Test func embeddingTitlePrefersMeaningfulAndRicherTitles() {
        #expect(Titled.embeddingTitle(text: "# Conversation\n\nbody", windowTitle: "Anemll on X: \"Hybrid ANE\" / X") == "Anemll on X: \"Hybrid ANE\"")
        #expect(Titled.embeddingTitle(
            text: "# ane-native\n\nbody", windowTitle: "paoloanzn/ane-native: Inference library for the Apple Neural Engine"
        ) == "paoloanzn/ane-native: Inference library for the Apple Neural Engine")
        #expect(Titled.embeddingTitle(text: "# River updates list\n\n- item", windowTitle: nil) == "River updates list")
        #expect(Titled.embeddingTitle(text: "Boarding pass for Lisbon", windowTitle: nil) == nil)
    }
}
