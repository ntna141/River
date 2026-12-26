#if os(macOS)
import AppKit
import Testing
@testable import RiverGrid

@MainActor @Suite(.serialized) struct CardTests {
    private static let styles: [CardStyle] = [.wide, .snug, .phoneGrid, .phoneList]

    @Test func textAlwaysFitsAboveTheTags() {
        for style in Self.styles {
            for card in Sample.cards(0..<120) {
                let isList = style == .phoneList
                let width: CGFloat = isList ? 360 : 200
                let height = isList ? CardText.height(of: card, query: "", style: style, width: width, isDark: false) : 210
                let room = height - style.footer(of: card)
                let layout = CardText.layout(
                    card, query: "", showsCaption: CardText.showsCaption(card), style: style, width: width - style.inset * 2, height: room, isDark: false
                )
                #expect(layout.y + layout.height <= room, "\(style.kind) \(card.id)")
                #expect(layout.lines.allSatisfy { $0.baseline <= layout.height }, "\(style.kind) \(card.id)")
                #expect(card.hasPreview ? layout.imageHeight > 0 && layout.imageHeight < layout.y : layout.imageHeight == 0)
            }
        }
    }

    @Test func aShortCaptionLeavesMoreRoomForThePicture() {
        func card(_ caption: String) -> GridCard {
            GridCard(
                id: caption, title: "Title", excerpt: caption, image: "picture", isTall: true, tags: ["alpha"], topics: ["alpha"],
                appID: nil, hasLink: false, isSnippet: true, isPinned: false
            )
        }
        for style in Self.styles {
            let pictures = [card("one short caption here"), card(Array(repeating: "many words", count: 40).joined(separator: " "))].map {
                CardText.layout($0, query: "", showsCaption: true, style: style, width: 200, height: 420, isDark: false)
            }
            #expect(pictures[0].imageHeight > pictures[1].imageHeight + 30)
            #expect(pictures.allSatisfy { $0.y + $0.height + style.text.captionBottom == 420 })
        }
    }

    @Test func stylesDoNotShareRememberedText() {
        let card = Sample.card("same", seed: 9)
        let heights = Self.styles.map {
            CardText.layout(card, query: "", showsCaption: false, style: $0, width: 170, height: 170, isDark: false).lines.map(\.baseline)
        }
        #expect(Set(heights).count == heights.count - 1)
    }

    @Test func tagsSitSideBySideWithThePickedOneFirst() throws {
        let card = GridCard(
            id: "tags", title: "Title", excerpt: "", image: nil, isTall: false, tags: ["Safari", "alpha", "beta", "gamma"],
            topics: ["alpha", "beta", "gamma"], appID: "app", hasLink: false, isSnippet: false, isPinned: false
        )
        for style in Self.styles {
            let tags = CardTags(card, picked: "gamma", style: style, hasIcon: false, isDark: false)
            #expect(tags.slots.map(\.name) == ["Safari", "gamma", "alpha", "beta"])
            #expect(tags.slots.map(\.isChip) == [false, true, true, true])
            #expect(zip(tags.slots, tags.slots.dropFirst()).allSatisfy { $0.frame.maxX < $1.frame.minX })
            let last = try #require(tags.slots.last)
            #expect(tags.name(at: last.frame.midX, reach: 0) == "beta")
            #expect(tags.name(at: last.frame.maxX + 1, reach: 0) == nil)
            #expect(tags.width >= last.frame.maxX)
            let shifted = CardTags(card, picked: nil, style: style, hasIcon: true, isDark: false)
            #expect(shifted.slots[0].frame.minX > tags.slots[0].frame.minX)
        }
    }

    @Test func thePinShowsOnHoverAndOnlyActsWhenReleasedOverIt() throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(5..<8)
        stage.show()
        let card = try #require(stage.card(0))
        let pin = NSPoint(x: card.bounds.maxX - 5, y: 5)
        stage.click(card, at: pin)
        #expect(stage.calls == ["open card-5"])
        stage.calls = []

        card.hover(at: NSPoint(x: 40, y: 40))
        #expect(card.toolTip == nil)
        card.hover(at: pin)
        #expect(card.toolTip == "Pin")
        stage.click(card, at: pin)
        #expect(stage.calls == ["pin card-5"])
        stage.calls = []

        let place = card.convert(pin, to: nil)
        let away = card.convert(NSPoint(x: 60, y: 60), to: nil)
        card.mouseDown(with: stage.event(.leftMouseDown, at: place))
        card.mouseDragged(with: stage.event(.leftMouseDragged, at: away))
        card.mouseUp(with: stage.event(.leftMouseUp, at: away))
        #expect(stage.calls.isEmpty)

        card.mouseDown(with: stage.event(.leftMouseDown, at: away))
        card.prepareForReuse()
        card.mouseUp(with: stage.event(.leftMouseUp, at: away))
        #expect(stage.calls.isEmpty && card.toolTip == nil)
    }
}
#endif
