import QuartzCore
import RiverDesign

@MainActor
final class CardFace {
    static let stillActions: [String: CAAction] = Dictionary(
        uniqueKeysWithValues: [
            "contents", "bounds", "position", "frame", "backgroundColor", "borderColor", "borderWidth", "hidden", "opacity", "colors", "transform",
        ].map { ($0, NSNull()) }
    )

    let bodyLayer = CALayer()
    let ringLayer = CALayer()
    let pinLayer = CALayer()
    private let selectionLayer = CALayer()
    private let imageClipLayer = CALayer()
    private let imageLayer = CALayer()
    private let dimLayer = CALayer()
    private let dividerLayer = CALayer()
    private let formatLayer = CALayer()
    private let textLayer = CardTextLayer()
    private let tagClipLayer = CALayer()
    private let tagLayer = CardTagLayer()
    private let leadingFadeLayer = CAGradientLayer()
    private let trailingFadeLayer = CAGradientLayer()

    private(set) var card: GridCard?
    private(set) var style: CardStyle
    private(set) var isDark = false
    private(set) var hasSelection = false
    private(set) var isLoading = false
    private var isSelected = false
    private var query = ""
    private var tag: String?
    private var showsCaption = false
    private var pictures: CardPictures?
    private var scale: CGFloat
    private let picture = CardPicture()
    private var icon: CGImage?
    private var iconTask: Task<Void, Never>?

    private var tags = CardTags()
    private var tagOffset: CGFloat = 0
    private var isTagRowExpanded = false
    private var textSize = CGSize(width: -1, height: -1)
    private var tagClipWidth: CGFloat = -1
    private var isTextStale = true
    private var isTagRowStale = true
    private let needsLayout: () -> Void

    var pin = CardBadges.Pin.hidden {
        didSet {
            if pin != oldValue { showBadges() }
        }
    }

    init(style: CardStyle, scale: CGFloat, needsLayout: @escaping () -> Void) {
        self.style = style
        self.scale = scale
        self.needsLayout = needsLayout

        for layer in [bodyLayer, ringLayer] {
            layer.cornerRadius = CardStyle.corner
            layer.cornerCurve = .continuous
        }
        bodyLayer.masksToBounds = true
        bodyLayer.borderWidth = 1
        ringLayer.borderWidth = 2
        imageClipLayer.masksToBounds = true
        imageLayer.contentsGravity = .resize
        tagClipLayer.masksToBounds = true
        for fade in [leadingFadeLayer, trailingFadeLayer] {
            fade.startPoint = CGPoint(x: 0, y: 0.5)
            fade.endPoint = CGPoint(x: 1, y: 0.5)
            fade.isHidden = true
        }
        for layer in [ringLayer, pinLayer, selectionLayer] {
            layer.isHidden = true
        }

        for layer in [imageLayer, dimLayer, dividerLayer, formatLayer] {
            imageClipLayer.addSublayer(layer)
        }
        for layer in [tagLayer, leadingFadeLayer, trailingFadeLayer] {
            tagClipLayer.addSublayer(layer)
        }
        for layer in [imageClipLayer, textLayer, tagClipLayer, ringLayer] {
            bodyLayer.addSublayer(layer)
        }
        for layer in [
            bodyLayer, ringLayer, pinLayer, selectionLayer, imageClipLayer, imageLayer, dimLayer, dividerLayer, formatLayer, textLayer,
            tagClipLayer, tagLayer, leadingFadeLayer, trailingFadeLayer,
        ] {
            layer.actions = Self.stillActions
        }
        picture.changed = { [weak self] in self?.showPicture() }
        applyColors()
    }

    func install(in host: CALayer, badgesIn badges: CALayer) {
        host.addSublayer(bodyLayer)
        badges.addSublayer(pinLayer)
        badges.addSublayer(selectionLayer)
    }

    func show(
        _ card: GridCard, style: CardStyle, pictures: CardPictures, query: String, tag: String?, isLoading: Bool = false,
        isSelected: Bool, hasSelection: Bool
    ) {
        self.pictures = pictures
        let hasNewSelection = isSelected != self.isSelected || hasSelection != self.hasSelection
        let hasNewContent = card != self.card || style != self.style || query != self.query || tag != self.tag || isLoading != self.isLoading
        self.card = card
        self.style = style
        self.query = query
        self.tag = tag
        self.isLoading = isLoading
        self.isSelected = isSelected
        self.hasSelection = hasSelection

        if hasNewSelection || hasNewContent {
            showBadges()
        }
        guard hasNewContent else {
            willDisplay()
            return
        }

        tagOffset = 0
        isTagRowExpanded = false
        showsCaption = CardText.showsCaption(card)
        still {
            for layer in [imageClipLayer, textLayer, tagClipLayer] {
                layer.opacity = isLoading ? 0.5 : 1
            }
            imageClipLayer.isHidden = !card.hasPreview
            loadPicture()
        }
        icon = nil
        cancelIcon()
        loadIcon()
        arrangeTags()
        markStale()
    }

    func restyle(_ style: CardStyle) {
        guard style != self.style else { return }
        self.style = style
        arrangeTags()
        markStale()
    }

    func reset() {
        picture.clear()
        cancelIcon()
        card = nil
        isSelected = false
        hasSelection = false
        tagOffset = 0
        isTagRowExpanded = false
        clearBacking()
        showBadges()
    }

    func willDisplay() {
        guard let card else { return }
        if card.hasPreview, picture.image == nil {
            loadPicture()
        }
        if icon == nil, iconTask == nil {
            loadIcon()
            if icon != nil {
                arrangeTags()
                markStale()
            }
        }
        textLayer.redrawIfCleared()
        if !tagClipLayer.isHidden {
            tagLayer.redrawIfCleared()
        }
    }

    func didEndDisplaying() {
        picture.clear()
        cancelIcon()
        clearBacking()
    }

    func keepPicture() {
        picture.keep()
    }

    func setAppearance(isDark: Bool, scale: CGFloat) {
        guard isDark != self.isDark || scale != self.scale else { return }
        self.isDark = isDark
        self.scale = scale
        applyColors()
        showBadges()
        arrangeTags()
        markStale()
    }

    func layout(in bounds: CGRect, besideTags: CGFloat = 0) {
        guard let card else { return }
        still {
            bodyLayer.frame = bounds
            ringLayer.frame = bounds
            let side = CardBadges.side
            let edge = CardBadges.center - side / 2
            pinLayer.frame = CGRect(x: bounds.width - edge - side, y: edge, width: side, height: side)
            selectionLayer.frame = CGRect(x: edge, y: edge, width: side, height: side)

            let row = style.tags.rowHeight
            let margin = style.tags.reachesEdges ? 0 : style.inset
            tagClipLayer.isHidden = card.tags.isEmpty
            tagClipLayer.frame = CGRect(
                x: margin, y: bounds.height - style.tags.bottom - row, width: max(0, bounds.width - margin * 2 - besideTags), height: row
            )
            layoutTags()
            layoutText(
                card, in: bounds.width,
                size: CGSize(width: max(0, bounds.width - style.inset * 2), height: max(0, bounds.height - style.footer(of: card)))
            )
        }
    }

    var tagRow: CGRect {
        tagClipLayer.frame
    }

    func tag(at point: CGPoint, reach: CGSize = .zero) -> String? {
        guard card?.tags.isEmpty == false, tagRow.insetBy(dx: 0, dy: -reach.height).contains(point) else { return nil }
        return tags.name(at: point.x - tagRow.minX + tagOffset, reach: reach.width)
    }

    var tagScroll: (offset: CGFloat, room: CGFloat) {
        (tagOffset, card?.tags.isEmpty == false ? max(0, tags.width - tagRow.width) : 0)
    }

    func scrollTags(to offset: CGFloat) {
        still {
            if !isTagRowExpanded {
                isTagRowExpanded = true
                isTagRowStale = true
                layoutTags()
            }
            tagOffset = min(max(0, offset), tagScroll.room)
            tagLayer.frame.origin.x = -tagOffset
            showFades()
        }
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private func markStale() {
        isTextStale = true
        isTagRowStale = true
        needsLayout()
    }

    private func clearBacking() {
        still {
            textLayer.clearBacking()
            tagLayer.clearBacking()
        }
    }

    private func applyColors() {
        let colors = CardColors.forMode(isDark: isDark)
        still {
            bodyLayer.backgroundColor = colors.card
            bodyLayer.borderColor = colors.line
            imageClipLayer.backgroundColor = colors.chip
            dimLayer.backgroundColor = colors.dim
            dividerLayer.backgroundColor = colors.line
            ringLayer.borderColor = colors.ink.cgColor
            leadingFadeLayer.colors = [colors.card, colors.cardClear]
            trailingFadeLayer.colors = [colors.cardClear, colors.card]
            for layer in [textLayer, tagLayer, pinLayer, selectionLayer, formatLayer] {
                layer.contentsScale = scale
            }
        }
    }

    private func showBadges() {
        let isPinned = card?.isPinned == true
        still {
            ringLayer.isHidden = !isSelected
            selectionLayer.isHidden = !isSelected
            if isSelected {
                selectionLayer.contents = badge(.selection).image
            }
            pinLayer.isHidden = isLoading || hasSelection || !(isPinned || pin != .hidden)
            if !pinLayer.isHidden {
                pinLayer.contents = badge(.pin(pin == .hidden ? .shown : pin, isPinned: isPinned)).image
            }
        }
    }

    private func badge(_ art: CardBadges.Art) -> CardBadges.Badge {
        CardBadges.badge(art, isDark: isDark, scale: scale)
    }

    private func layoutText(_ card: GridCard, in width: CGFloat, size: CGSize) {
        guard isTextStale || abs(size.width - textSize.width) >= 0.5 || abs(size.height - textSize.height) >= 0.5 else {
            layoutPicture()
            return
        }
        isTextStale = false
        textSize = size
        let layout = CardText.layout(
            card, query: query, showsCaption: showsCaption, style: style, width: size.width, height: size.height, isDark: isDark
        )
        textLayer.frame = CGRect(x: style.inset, y: layout.y, width: size.width, height: layout.height)
        textLayer.update(layout.lines)
        imageClipLayer.frame = CGRect(x: 0, y: 0, width: width, height: layout.imageHeight)
        layoutPicture()
    }

    private func loadPicture() {
        guard let card, let name = card.image, let pictures else {
            picture.clear()
            return
        }
        picture.show(name, maxSide: style.pictureSide(of: card), fetch: pictures.fetchImage)
    }

    private func showPicture() {
        still {
            imageLayer.contents = picture.image
            layoutPicture()
        }
    }

    private func layoutPicture() {
        guard let card, card.hasPreview else { return }
        let room = imageClipLayer.bounds
        dimLayer.frame = room
        dividerLayer.frame = CGRect(x: 0, y: max(0, room.height - 1), width: room.width, height: 1)
        if let format = card.format {
            let label = badge(.format(format))
            formatLayer.contents = label.image
            formatLayer.frame = CGRect(
                origin: CGPoint(x: style.formatInset, y: room.height - style.formatInset - label.size.height), size: label.size
            )
        } else {
            formatLayer.contents = nil
        }
        guard let image = picture.image, room.width > 0, room.height > 0, image.width > 0, image.height > 0 else {
            imageLayer.frame = .zero
            return
        }
        let grown = max(room.width / CGFloat(image.width), room.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * grown, height: CGFloat(image.height) * grown)
        let isCentered = style.centersPictures && (card.format == nil || card.format == "PDF")
        imageLayer.frame = CGRect(origin: CGPoint(x: isCentered ? (room.width - size.width) / 2 : 0, y: 0), size: size)
    }

    private func cancelIcon() {
        iconTask?.cancel()
        iconTask = nil
    }

    private func loadIcon() {
        guard let card, let appID = card.appID, CardTags.hasOrigin(card), let pictures, let load = pictures.loadIcon else { return }
        icon = pictures.cachedIcon(appID)
        guard icon == nil else { return }
        iconTask = Task { [weak self] in
            let loaded = await load(appID)
            guard !Task.isCancelled, let self, let loaded, self.card?.id == card.id else { return }
            self.icon = loaded
            self.arrangeTags()
            self.markStale()
        }
    }

    private func arrangeTags() {
        guard let card else { return }
        tags = CardTags(card, picked: tag, style: style, hasIcon: icon != nil, isDark: isDark)
    }

    private func layoutTags() {
        let width = tagRow.width
        let row = style.tags
        if abs(width - tagClipWidth) >= 0.5 {
            tagClipWidth = width
            isTagRowStale = true
        }
        tagOffset = min(tagOffset, tagScroll.room)
        tagLayer.frame = CGRect(
            x: -tagOffset, y: 0, width: isTagRowExpanded ? max(tags.width, width) : min(tags.width, width), height: row.rowHeight
        )
        leadingFadeLayer.frame = CGRect(x: 0, y: 0, width: row.leadingFade, height: row.rowHeight)
        trailingFadeLayer.frame = CGRect(x: max(0, width - row.trailingFade), y: 0, width: row.trailingFade, height: row.rowHeight)
        showFades()

        guard isTagRowStale else { return }
        isTagRowStale = false
        let chip = CardColors.forMode(isDark: isDark).chip
        var drawing = CardTagLayer.Drawing()
        drawing.icon = icon
        drawing.iconFrame = CGRect(
            x: row.reachesEdges ? style.inset : 0, y: (row.rowHeight - CardTags.iconSide) / 2, width: CardTags.iconSide, height: CardTags.iconSide
        )
        for slot in tags.slots where isTagRowExpanded || slot.frame.minX <= width {
            if slot.isChip {
                drawing.chips.append(CardTagLayer.Chip(frame: slot.frame, corner: row.chipCorner, color: chip))
            }
            drawing.lines.append(CardTextLayer.DrawnLine(
                line: slot.line.line, x: slot.frame.minX + (slot.isChip ? CardStyle.chipPadding : row.originPadding),
                baseline: slot.frame.midY + (slot.line.ascent - slot.line.descent) / 2
            ))
        }
        tagLayer.update(drawing)
    }

    private func showFades() {
        let (offset, room) = tagScroll
        leadingFadeLayer.isHidden = room <= 0.5 || offset <= 0.5
        trailingFadeLayer.isHidden = room <= 0.5 || offset >= room - 0.5
    }
}
