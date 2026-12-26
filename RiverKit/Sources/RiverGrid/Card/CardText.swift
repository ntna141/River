import CoreText
import Foundation
import RiverDesign

@MainActor
enum CardText {
    struct Layout {
        let lines: [CardTextLayer.DrawnLine]
        let y: CGFloat
        let height: CGFloat
        let imageHeight: CGFloat
    }

    struct Key: Hashable {
        let id: GridCard.ID
        let title: String
        let excerpt: String
        let query: String
        let hasPreview: Bool
        let isTall: Bool
        let showsCaption: Bool
        let style: CardStyle.Kind
        let width: Int
        let height: Int
        let isDark: Bool
    }

    #if os(macOS)
    static var cache = CardCache<Key, Layout>(limit: 200, idleLimit: 48)
    #else
    static var cache = CardCache<Key, Layout>(limit: 1200, idleLimit: 240)
    #endif

    static func showsCaption(_ card: GridCard) -> Bool {
        card.hasPreview && card.isSnippet && card.excerpt.split { !$0.isLetter }.filter { $0.count >= 2 }.count >= 4
    }

    static func height(of card: GridCard, query: String, style: CardStyle, width: CGFloat, isDark: Bool) -> CGFloat {
        if card.hasPreview {
            return card.isTall ? 380 : 252
        }
        let text = layout(
            card, query: query, showsCaption: false, style: style, width: max(0, width - style.inset * 2), height: 0, isDark: isDark
        )
        return ceil(style.inset + text.height + style.text.bottom + style.footer(of: card))
    }

    static func layout(
        _ card: GridCard, query: String, showsCaption: Bool, style: CardStyle, width: CGFloat, height: CGFloat, isDark: Bool
    ) -> Layout {
        let showsExcerpt = !card.hasPreview || showsCaption
        let key = Key(
            id: card.id, title: card.title, excerpt: showsExcerpt ? card.excerpt : "", query: showsExcerpt ? query : "",
            hasPreview: card.hasPreview, isTall: card.isTall, showsCaption: showsCaption, style: style.kind,
            width: Int((width * 2).rounded()),
            height: card.hasPreview || style.text.excerptLines == nil ? Int((height * 2).rounded()) : 0, isDark: isDark
        )
        return cache.value(for: key) {
            let colors = CardColors.forMode(isDark: isDark)
            let title = NSAttributedString(
                string: card.title, attributes: [.font: style.text.title, .kern: style.text.kern, .foregroundColor: colors.ink]
            )
            let excerpt = showsExcerpt
                ? excerptString(card.excerpt, query: query, font: card.hasPreview ? style.text.caption : style.text.excerpt, colors: colors)
                : nil
            if let excerpt, !card.hasPreview {
                return written(title, excerpt: excerpt, style: style, width: width, height: height)
            }
            return pictured(title, caption: excerpt, isTall: card.isTall, style: style.text, width: width, height: height)
        }
    }

    private static func written(
        _ title: NSAttributedString, excerpt: NSAttributedString, style: CardStyle, width: CGFloat, height: CGFloat
    ) -> Layout {
        let text = style.text
        let heading = lines(of: title, font: text.title, width: width, atMost: 2, spacing: text.titleSpacing, from: 0)
        let start = heading.height + text.excerptGap
        let room = max(0, height - style.inset - text.bottom)
        let count: Int
        if let fixed = text.excerptLines {
            count = fixed
        } else {
            let line = text.excerpt.cardLineHeight
            let left = room - start
            count = left >= line ? Int((left + CardStyle.excerptSpacing) / (line + CardStyle.excerptSpacing)) : 0
        }
        let body = lines(of: excerpt, font: text.excerpt, width: width, atMost: count, spacing: CardStyle.excerptSpacing, from: start)
        let used = body.lines.isEmpty ? heading.height : start + body.height
        return Layout(
            lines: heading.lines + body.lines, y: style.inset, height: text.excerptLines == nil ? min(room, used) : used, imageHeight: 0
        )
    }

    private static func pictured(
        _ title: NSAttributedString, caption: NSAttributedString?, isTall: Bool, style: CardStyle.Text, width: CGFloat, height: CGFloat
    ) -> Layout {
        let heading = lines(of: title, font: style.title, width: width, atMost: 1, spacing: style.titleSpacing, from: 0)
        var drawn = heading.lines
        var used = max(heading.height, style.title.cardLineHeight)
        if let caption {
            let count = isTall ? style.tallCaptionLines : 2
            let start = used + CardStyle.captionGap
            let body = lines(of: caption, font: style.caption, width: width, atMost: count, spacing: style.captionSpacing, from: start)
            drawn += body.lines
            if !body.lines.isEmpty {
                used = start + body.height + style.captionTail
            }
        }
        let imageHeight = max(0, height - style.pictureGap - used - style.captionBottom)
        return Layout(lines: drawn, y: imageHeight + style.pictureGap, height: used, imageHeight: imageHeight)
    }

    private static func lines(
        of text: NSAttributedString, font: PlatformFont, width: CGFloat, atMost limit: Int, spacing: CGFloat, from start: CGFloat
    ) -> (lines: [CardTextLayer.DrawnLine], height: CGFloat) {
        let length = text.length
        guard length > 0, width > 1, limit > 0 else { return ([], 0) }
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        let lineHeight = font.cardLineHeight
        let ascent = ceil(font.ascender)
        var lines: [CardTextLayer.DrawnLine] = []
        lines.reserveCapacity(limit)
        var offset = 0
        while offset < length, lines.count < limit {
            let count = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
            guard count > 0 else { break }
            let isCut = lines.count == limit - 1 && offset + count < length
            let line = (isCut ? cutLine(typesetter, of: text, from: offset, width: width, look: offset + count - 1) : nil)
                ?? CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
            let top = start + CGFloat(lines.count) * (lineHeight + spacing)
            lines.append(CardTextLayer.DrawnLine(line: line, x: 0, baseline: top + ascent))
            offset += count
        }
        guard !lines.isEmpty else { return ([], 0) }
        return (lines, CGFloat(lines.count) * (lineHeight + spacing) - spacing)
    }

    private static func cutLine(
        _ typesetter: CTTypesetter, of text: NSAttributedString, from offset: Int, width: CGFloat, look: Int
    ) -> CTLine? {
        let rest = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: text.length - offset))
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: text.attributes(at: look, effectiveRange: nil)))
        return CTLineCreateTruncatedLine(rest, Double(width), .end, dots)
    }

    private static func excerptString(_ text: String, query: String, font: PlatformFont, colors: CardColors) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: colors.gray])
        for range in SearchWords.ranges(of: query, in: text) {
            string.addAttribute(.foregroundColor, value: colors.ink, range: range)
        }
        return string
    }
}

private extension PlatformFont {
    var cardLineHeight: CGFloat {
        ceil(ascender - descender + leading)
    }
}
