import CoreGraphics
import RiverDesign

struct CardStyle: Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case wide, snug, phoneGrid, phoneList
    }

    struct Text: @unchecked Sendable {
        let title: PlatformFont
        let excerpt: PlatformFont
        let caption: PlatformFont
        let kern: CGFloat
        let titleSpacing: CGFloat
        let captionSpacing: CGFloat
        let excerptGap: CGFloat
        let excerptLines: Int?
        let tallCaptionLines: Int
        let bottom: CGFloat
        let captionBottom: CGFloat
        let captionTail: CGFloat
        let pictureGap: CGFloat
    }

    struct Tags: @unchecked Sendable {
        let font: PlatformFont
        let chipHeight: CGFloat
        let chipCorner: CGFloat
        let chipSpacing: CGFloat
        let originSpacing: CGFloat
        let originPadding: CGFloat
        let rowHeight: CGFloat
        let top: CGFloat
        let bottom: CGFloat
        let leadingFade: CGFloat
        let trailingFade: CGFloat
        let reachesEdges: Bool
        let isAlwaysShown: Bool
    }

    static let corner: CGFloat = 14
    static let chipPadding: CGFloat = 7
    static let excerptSpacing: CGFloat = 4
    static let captionGap: CGFloat = 4

    let kind: Kind
    let inset: CGFloat
    let formatInset: CGFloat
    let centersPictures: Bool
    let text: Text
    let tags: Tags

    static func == (one: CardStyle, other: CardStyle) -> Bool {
        one.kind == other.kind
    }

    func pictureSide(of card: GridCard) -> Int {
        kind == .phoneList || card.isTall ? 900 : 600
    }

    func footer(of card: GridCard) -> CGFloat {
        guard card.tags.isEmpty, !tags.isAlwaysShown else { return tags.top + tags.rowHeight + tags.bottom }
        return card.hasPreview ? 12 : inset - 4
    }
}

extension CardStyle {
    static let wide = mac(.wide, inset: 20)
    static let snug = mac(.snug, inset: 14)

    static let phoneGrid = CardStyle(
        kind: .phoneGrid, inset: 14, formatInset: 8, centersPictures: true,
        text: Text(
            title: .systemFont(ofSize: 14, weight: .semibold), excerpt: .systemFont(ofSize: 13), caption: .systemFont(ofSize: 12),
            kern: -0.2, titleSpacing: 0, captionSpacing: 2.5, excerptGap: 7, excerptLines: nil, tallCaptionLines: 4,
            bottom: 4, captionBottom: 2, captionTail: 0, pictureGap: 10
        ),
        tags: Tags(
            font: .systemFont(ofSize: 11, weight: .medium), chipHeight: 20, chipCorner: 6, chipSpacing: 6, originSpacing: 6, originPadding: 0,
            rowHeight: 22, top: 4, bottom: 10, leadingFade: 10, trailingFade: 20, reachesEdges: true, isAlwaysShown: false
        )
    )

    static let phoneList = CardStyle(
        kind: .phoneList, inset: 18, formatInset: 8, centersPictures: true,
        text: Text(
            title: .systemFont(ofSize: 16, weight: .semibold), excerpt: .systemFont(ofSize: 15), caption: .systemFont(ofSize: 13),
            kern: -0.2, titleSpacing: 0, captionSpacing: 2.5, excerptGap: 8, excerptLines: 3, tallCaptionLines: 3,
            bottom: 4, captionBottom: 2, captionTail: 0, pictureGap: 12
        ),
        tags: Tags(
            font: .systemFont(ofSize: 12, weight: .medium), chipHeight: 22, chipCorner: 6, chipSpacing: 8, originSpacing: 8, originPadding: 0,
            rowHeight: 24, top: 6, bottom: 12, leadingFade: 14, trailingFade: 24, reachesEdges: true, isAlwaysShown: false
        )
    )

    private static func mac(_ kind: Kind, inset: CGFloat) -> CardStyle {
        CardStyle(
            kind: kind, inset: inset, formatInset: 10, centersPictures: false,
            text: Text(
                title: .systemFont(ofSize: 14, weight: .semibold), excerpt: .systemFont(ofSize: 13), caption: .systemFont(ofSize: 13),
                kern: -0.14, titleSpacing: 1, captionSpacing: 4, excerptGap: 10, excerptLines: nil, tallCaptionLines: 4,
                bottom: 8, captionBottom: 4, captionTail: 4, pictureGap: 12
            ),
            tags: Tags(
                font: .systemFont(ofSize: 11, weight: .medium), chipHeight: 20, chipCorner: 5, chipSpacing: 5, originSpacing: 10, originPadding: 1,
                rowHeight: 24, top: 0, bottom: 10, leadingFade: 14, trailingFade: 14, reachesEdges: false, isAlwaysShown: true
            )
        )
    }
}
