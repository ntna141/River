import CoreText
import Foundation
import RiverDesign

@MainActor
struct CardTags {
    struct Slot {
        let name: String
        let isChip: Bool
        let frame: CGRect
        let line: Line
    }

    struct Line {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
    }

    struct Key: Hashable {
        let tag: String
        let isChip: Bool
        let isDark: Bool
        let size: CGFloat
    }

    #if os(macOS)
    static var cache = CardCache<Key, Line>(limit: 512, idleLimit: 128)
    #else
    static var cache = CardCache<Key, Line>(limit: 1024, idleLimit: 256)
    #endif

    static let iconSide: CGFloat = 14
    private static let iconSpace: CGFloat = 19

    private(set) var slots: [Slot] = []
    private(set) var width: CGFloat = 0

    init() {}

    init(_ card: GridCard, picked: String?, style: CardStyle, hasIcon: Bool, isDark: Bool) {
        guard !card.tags.isEmpty else { return }
        let topics = Set(card.topics)
        let tags = style.tags
        let ordered = picked.map(topics.contains) == true
            ? GridCard.ordered(card.tags, picked: picked, keepingLeading: Self.hasOrigin(card))
            : card.tags
        let edge = tags.reachesEdges ? style.inset : 0
        var x = edge + (hasIcon ? Self.iconSpace : 0)
        var end = x
        slots.reserveCapacity(ordered.count)
        for tag in ordered {
            let isChip = topics.contains(tag)
            let line = Self.line(tag, isChip: isChip, font: tags.font, isDark: isDark)
            let width = ceil(line.width) + (isChip ? CardStyle.chipPadding : tags.originPadding) * 2
            let frame = CGRect(x: x, y: (tags.rowHeight - tags.chipHeight) / 2, width: width, height: tags.chipHeight)
            slots.append(Slot(name: tag, isChip: isChip, frame: frame, line: line))
            end = frame.maxX
            x = end + (isChip ? tags.chipSpacing : tags.originSpacing)
        }
        width = ceil(end + edge)
    }

    static func hasOrigin(_ card: GridCard) -> Bool {
        card.tags.first.map { !card.topics.contains($0) } ?? false
    }

    func name(at x: CGFloat, reach: CGFloat) -> String? {
        slots.first { x >= $0.frame.minX - reach && x <= $0.frame.maxX + reach }?.name
    }

    private static func line(_ tag: String, isChip: Bool, font: PlatformFont, isDark: Bool) -> Line {
        cache.value(for: Key(tag: tag, isChip: isChip, isDark: isDark, size: font.pointSize)) {
            let colors = CardColors.forMode(isDark: isDark)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: isChip ? "#\(tag)" : tag, attributes: [.font: font, .foregroundColor: isChip ? colors.body : colors.gray]
            ))
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            return Line(line: line, width: CGFloat(width), ascent: ascent, descent: descent)
        }
    }
}
