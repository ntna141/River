import Foundation
import Testing
@testable import RiverLibrary

@Suite struct ReadableFileTests {
    private let page = """
        3.1 Encoder and Decoder Stacks
        The encoder is composed of a stack of identical layers. Each layer has two sub-
        layers, and the first is a multi-head self-attention mechanism that we describe in
        the next section.
        We employ a residual connection around each of the layers, followed by a normal-
        ization step.
        1. A list keeps its own line even when the line before it is as long as the others
        2. And so does the next one
        """

    @Test func brokenLinesOfAPageBecomeParagraphs() {
        #expect(ReadableFile.paragraphs(page).components(separatedBy: "\n\n") == [
            "3.1 Encoder and Decoder Stacks",
            "The encoder is composed of a stack of identical layers. Each layer has two sublayers, and the first is a multi-head"
                + " self-attention mechanism that we describe in the next section.",
            "We employ a residual connection around each of the layers, followed by a normalization step.",
            "1. A list keeps its own line even when the line before it is as long as the others",
            "2. And so does the next one",
        ])
    }

    @Test func shortLinesAreLeftAsTheyAre() {
        #expect(ReadableFile.paragraphs("Coffee 3.50\nTea 2.00\nTotal 5.50") == "Coffee 3.50\n\nTea 2.00\n\nTotal 5.50")
        #expect(ReadableFile.paragraphs(" \n") == "")
    }

    @Test func onlyCodeIsFencedAndOnlyPDFsAreJoined() {
        #expect(ReadableFile.text(["let tide = 4\n"], type: .swiftSource) == "```\nlet tide = 4\n```")
        #expect(ReadableFile.text(["One\nTwo"], type: .plainText) == "One\nTwo")
        #expect(ReadableFile.text(["One", "", "Two"], type: .pdf) == "One\n\nTwo")
    }
}
