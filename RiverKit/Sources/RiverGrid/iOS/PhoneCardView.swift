#if os(iOS)
import CoreText
import QuartzCore
import RiverDesign
import RiverImages
import UIKit

@MainActor
final class PhoneCardView: UIView, UIGestureRecognizerDelegate {
    private struct TagSlot {
        let name: String
        let isChip: Bool
        let frame: CGRect
        let cached: TagLineCache.Item
    }

    static let cornerRadius: CGFloat = 14
    private static let badgeSide: CGFloat = 24
    private static let badgeOffset: CGFloat = 6
    private static let formatInset: CGFloat = 8
    private static let chipCornerRadius: CGFloat = 6
    private static let chipHorizontalPadding: CGFloat = 7
    private static let compactTitleFont = UIFont.systemFont(ofSize: 14, weight: .semibold)
    private static let listTitleFont = UIFont.systemFont(ofSize: 16, weight: .semibold)
    private static let compactExcerptFont = UIFont.systemFont(ofSize: 13)
    private static let listExcerptFont = UIFont.systemFont(ofSize: 15)
    private static let compactCaptionFont = UIFont.systemFont(ofSize: 12)
    private static let listCaptionFont = UIFont.systemFont(ofSize: 13)
    private static let compactTitleLineHeight = ceil(compactTitleFont.lineHeight)
    private static let listTitleLineHeight = ceil(listTitleFont.lineHeight)
    private static let compactExcerptRawLineHeight = ceil(compactExcerptFont.lineHeight)
    private static let listExcerptRawLineHeight = ceil(listExcerptFont.lineHeight)
    private static let compactCaptionRawLineHeight = ceil(compactCaptionFont.lineHeight)
    private static let listCaptionRawLineHeight = ceil(listCaptionFont.lineHeight)
    private static let noActions: [String: CAAction] = [
        "contents": NSNull(),
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "backgroundColor": NSNull(),
        "borderColor": NSNull(),
        "borderWidth": NSNull(),
        "hidden": NSNull(),
        "opacity": NSNull(),
        "colors": NSNull(),
        "transform": NSNull(),
    ]

    let bodyView = UIView()
    private let bodyLayer = CALayer()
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
    private let selectionRing = CALayer()
    private let pinLayer = CALayer()
    private let selectionBadgeLayer = CALayer()
    private let tagPanRecognizer = UIPanGestureRecognizer()

    private var entry: GridCard?
    private var isCompact = true
    private var pictures: PhoneGridPictures?
    private var query = ""
    private var activeTag: String?
    private var isSelectedCard = false
    private var hasSelection = false
    private var onPick: (String) -> Void = { _ in }

    private var loadedName: String?
    private var loadedMaxSide = 0
    private var loadedImage: CGImage?
    private var imageTask: Task<Void, Never>?

    private var isDark = false
    private var displayScale: CGFloat = 3
    private var tagSlots: [TagSlot] = []
    private var tagContentWidth: CGFloat = 0
    private var tagScrollOffset: CGFloat = 0
    private var tagPanStartOffset: CGFloat = 0
    private var lastTextWidth: CGFloat = -1
    private var lastContentHeight: CGFloat = -1
    private var lastTagClipWidth: CGFloat = -1
    private var textDirty = true
    private var tagsDirty = true
    private var cachedShowsCaption = false

    static func thumbnailSize(for entry: GridCard, compact: Bool) -> Int {
        compact ? (entry.isTall ? 900 : 600) : 900
    }

    static func trimCaches() {
        CardTextLayoutCache.trim()
        TagLineCache.trim()
    }

    static func clearCaches() {
        CardTextLayoutCache.clear()
        TagLineCache.clear()
        BadgeImages.clear()
    }

    static func showsCaption(for entry: GridCard) -> Bool {
        entry.isSnippet && entry.excerpt.split { !$0.isLetter }.filter { $0.count >= 2 }.count >= 4
    }

    static func measureListHeight(for entry: GridCard, query: String, cardWidth: CGFloat, isDark: Bool) -> CGFloat {
        if entry.hasPreview {
            return entry.isTall ? 380 : 252
        }
        let inset: CGFloat = 18
        let textWidth = max(0, cardWidth - inset * 2)
        let footerHeight: CGFloat = entry.tags.isEmpty ? (inset - 4) : (6 + 24 + 12)
        let layout = textLayout(
            entry: entry,
            query: query,
            isCompact: false,
            showsCaption: false,
            textWidth: textWidth,
            contentHeight: 0,
            isDark: isDark
        )
        return ceil(inset + layout.textHeight + 4 + footerHeight)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        backgroundColor = .clear
        layer.actions = Self.noActions

        bodyView.clipsToBounds = false
        bodyView.isUserInteractionEnabled = false
        bodyView.layer.actions = Self.noActions
        addSubview(bodyView)

        bodyLayer.cornerRadius = Self.cornerRadius
        bodyLayer.cornerCurve = .continuous
        bodyLayer.masksToBounds = true
        bodyLayer.borderWidth = 1
        bodyLayer.actions = Self.noActions
        bodyView.layer.addSublayer(bodyLayer)

        imageClipLayer.masksToBounds = true
        imageClipLayer.actions = Self.noActions
        imageLayer.contentsGravity = .resize
        imageLayer.actions = Self.noActions
        dimLayer.actions = Self.noActions
        dividerLayer.actions = Self.noActions
        imageClipLayer.addSublayer(imageLayer)
        imageClipLayer.addSublayer(dimLayer)
        imageClipLayer.addSublayer(dividerLayer)
        formatLayer.actions = Self.noActions
        imageClipLayer.addSublayer(formatLayer)
        bodyLayer.addSublayer(imageClipLayer)

        textLayer.actions = Self.noActions
        bodyLayer.addSublayer(textLayer)

        tagClipLayer.masksToBounds = true
        tagClipLayer.actions = Self.noActions
        tagLayer.actions = Self.noActions
        tagClipLayer.addSublayer(tagLayer)

        leadingFadeLayer.startPoint = CGPoint(x: 0, y: 0.5)
        leadingFadeLayer.endPoint = CGPoint(x: 1, y: 0.5)
        leadingFadeLayer.isHidden = true
        leadingFadeLayer.actions = Self.noActions
        tagClipLayer.addSublayer(leadingFadeLayer)

        trailingFadeLayer.startPoint = CGPoint(x: 0, y: 0.5)
        trailingFadeLayer.endPoint = CGPoint(x: 1, y: 0.5)
        trailingFadeLayer.isHidden = true
        trailingFadeLayer.actions = Self.noActions
        tagClipLayer.addSublayer(trailingFadeLayer)

        bodyLayer.addSublayer(tagClipLayer)

        selectionRing.borderWidth = 2
        selectionRing.cornerRadius = Self.cornerRadius
        selectionRing.cornerCurve = .continuous
        selectionRing.isHidden = true
        selectionRing.actions = Self.noActions
        bodyLayer.addSublayer(selectionRing)

        pinLayer.isHidden = true
        pinLayer.actions = Self.noActions
        layer.addSublayer(pinLayer)

        selectionBadgeLayer.isHidden = true
        selectionBadgeLayer.actions = Self.noActions
        layer.addSublayer(selectionBadgeLayer)

        tagPanRecognizer.addTarget(self, action: #selector(handleTagPan(_:)))
        tagPanRecognizer.delegate = self
        addGestureRecognizer(tagPanRecognizer)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.refreshAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    var tagScrollGesture: UIPanGestureRecognizer {
        tagPanRecognizer
    }

    private var inset: CGFloat {
        isCompact ? 14 : 18
    }

    private var chipHeight: CGFloat {
        isCompact ? 20 : 22
    }

    private var tagRowHeight: CGFloat {
        chipHeight + 2
    }

    private var tagSpacing: CGFloat {
        isCompact ? 6 : 8
    }

    private var tagTopPadding: CGFloat {
        isCompact ? 4 : 6
    }

    private var tagBottomPadding: CGFloat {
        isCompact ? 10 : 12
    }

    func prepareForReuse() {
        cancelImage()
        entry = nil
        isSelectedCard = false
        hasSelection = false
        tagScrollOffset = 0
        tagSlots = []
        tagContentWidth = 0
        lastTextWidth = -1
        lastContentHeight = -1
        lastTagClipWidth = -1
        textDirty = true
        tagsDirty = true
        setPressed(false, animated: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.clearBacking()
        tagLayer.clearBacking()
        selectionRing.isHidden = true
        selectionBadgeLayer.isHidden = true
        pinLayer.isHidden = true
        CATransaction.commit()
    }

    func didEndDisplaying() {
        cancelImage()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.clearBacking()
        tagLayer.clearBacking()
        CATransaction.commit()
    }

    func willDisplay() {
        guard let entry else { return }
        if entry.hasPreview, loadedImage == nil, let pictures {
            loadImage(for: entry, pictures: pictures)
        }
        if textLayer.contents == nil, !textLayer.isHidden, !textLayer.frame.isEmpty {
            textLayer.setNeedsDisplay()
        }
        if tagLayer.contents == nil, !tagClipLayer.isHidden, !tagLayer.frame.isEmpty {
            tagLayer.setNeedsDisplay()
        }
    }

    func setPressed(_ pressed: Bool, animated: Bool = true) {
        let targetTransform = pressed ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
        let targetAlpha: CGFloat = pressed ? 0.88 : 1
        guard transform != targetTransform || alpha != targetAlpha else { return }
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.transform = targetTransform
                self.alpha = targetAlpha
            }
        } else {
            transform = targetTransform
            alpha = targetAlpha
        }
    }

    func configure(
        entry: GridCard,
        isCompact: Bool,
        pictures: PhoneGridPictures,
        query: String,
        activeTag: String?,
        isSelected: Bool,
        hasSelection: Bool,
        pick: @escaping (String) -> Void
    ) {
        self.pictures = pictures
        onPick = pick

        let selectionChanged = isSelected != isSelectedCard || hasSelection != self.hasSelection
        isSelectedCard = isSelected
        self.hasSelection = hasSelection

        let contentChanged = entry != self.entry
            || isCompact != self.isCompact
            || query != self.query
            || activeTag != self.activeTag

        self.entry = entry
        self.isCompact = isCompact
        self.query = query
        self.activeTag = activeTag

        if selectionChanged || contentChanged {
            applySelection()
            applyPin()
        }

        guard contentChanged else {
            willDisplay()
            return
        }

        tagScrollOffset = 0
        cachedShowsCaption = entry.hasPreview && Self.showsCaption(for: entry)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if entry.hasPreview {
            imageClipLayer.isHidden = false
            dividerLayer.isHidden = false
            loadImage(for: entry, pictures: pictures)
        } else {
            cancelImage()
            imageClipLayer.isHidden = true
            dividerLayer.isHidden = true
        }
        CATransaction.commit()

        configureTags(for: entry, activeTag: activeTag)
        textDirty = true
        tagsDirty = true
        setNeedsLayout()
    }

    func tagHit(at point: CGPoint) -> String? {
        guard !tagClipLayer.isHidden else { return nil }
        let hitRect = tagClipLayer.frame.insetBy(dx: 0, dy: -6)
        guard hitRect.contains(point) else { return nil }
        let x = point.x - tagClipLayer.frame.minX + tagScrollOffset
        for slot in tagSlots {
            if x >= slot.frame.minX - 2 && x <= slot.frame.maxX + 2 {
                return slot.name
            }
        }
        return nil
    }

    func canHandleHorizontalTagPan(at point: CGPoint) -> Bool {
        guard !isCompact, !tagClipLayer.isHidden else { return false }
        let maxOffset = tagContentWidth - tagClipLayer.bounds.width
        guard maxOffset > 0.5 else { return false }
        return tagClipLayer.frame.insetBy(dx: 0, dy: -6).contains(point)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === tagPanRecognizer else { return true }
        let point = tagPanRecognizer.location(in: self)
        guard canHandleHorizontalTagPan(at: point) else { return false }
        let velocity = tagPanRecognizer.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) * 1.2
    }

    @objc func handleTagPan(_ gesture: UIPanGestureRecognizer) {
        let maxOffset = max(0, tagContentWidth - tagClipLayer.bounds.width)
        guard maxOffset > 0.5 else { return }
        switch gesture.state {
        case .began:
            tagPanStartOffset = tagScrollOffset
        case .changed:
            let dx = gesture.translation(in: self).x
            tagScrollOffset = min(max(0, tagPanStartOffset - dx), maxOffset)
            updateTagScrollPosition()
        default:
            break
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshAppearance()
    }

    private func refreshAppearance() {
        let nextDark = traitCollection.userInterfaceStyle == .dark
        let nextScale = traitCollection.displayScale > 0 ? traitCollection.displayScale : (window?.screen.scale ?? 3)
        let changed = nextDark != isDark || nextScale != displayScale
        isDark = nextDark
        displayScale = nextScale
        applyAppearance()
        if changed, let entry {
            configureTags(for: entry, activeTag: activeTag)
            textDirty = true
            tagsDirty = true
            setNeedsLayout()
        }
    }

    private func applyAppearance() {
        let colors = CardColors.forMode(isDark: isDark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bodyLayer.backgroundColor = colors.card
        bodyLayer.borderColor = colors.line
        imageClipLayer.backgroundColor = colors.chip
        dimLayer.backgroundColor = colors.dim
        dividerLayer.backgroundColor = colors.line
        selectionRing.borderColor = colors.ink
        leadingFadeLayer.colors = [colors.card, colors.cardClear]
        trailingFadeLayer.colors = [colors.cardClear, colors.card]
        textLayer.contentsScale = displayScale
        tagLayer.contentsScale = displayScale
        pinLayer.contentsScale = displayScale
        selectionBadgeLayer.contentsScale = displayScale
        if !selectionBadgeLayer.isHidden {
            selectionBadgeLayer.contents = BadgeImages.selection(isDark: isDark, scale: displayScale)
        }
        if !pinLayer.isHidden {
            pinLayer.contents = BadgeImages.pin(isDark: isDark, scale: displayScale)
        }
        CATransaction.commit()
    }

    private func applySelection() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionRing.isHidden = !isSelectedCard
        selectionBadgeLayer.isHidden = !isSelectedCard
        if isSelectedCard {
            selectionBadgeLayer.contentsScale = displayScale
            selectionBadgeLayer.contents = BadgeImages.selection(isDark: isDark, scale: displayScale)
        }
        CATransaction.commit()
    }

    private func applyPin() {
        let show = (entry?.isPinned == true) && !hasSelection
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pinLayer.isHidden = !show
        if show {
            pinLayer.contentsScale = displayScale
            pinLayer.contents = BadgeImages.pin(isDark: isDark, scale: displayScale)
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let entry else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let width = bounds.width
        let height = bounds.height
        bodyView.frame = bounds
        bodyLayer.frame = bounds
        selectionRing.frame = bounds
        pinLayer.frame = CGRect(
            x: width - Self.badgeSide + Self.badgeOffset,
            y: -Self.badgeOffset,
            width: Self.badgeSide,
            height: Self.badgeSide
        )
        selectionBadgeLayer.frame = CGRect(
            x: -Self.badgeOffset,
            y: -Self.badgeOffset,
            width: Self.badgeSide,
            height: Self.badgeSide
        )

        let footerHeight: CGFloat
        if entry.tags.isEmpty {
            tagClipLayer.isHidden = true
            footerHeight = entry.hasPreview ? 12 : inset - 4
        } else {
            tagClipLayer.isHidden = false
            let rowHeight = tagRowHeight
            let tagY = height - tagBottomPadding - rowHeight
            tagClipLayer.frame = CGRect(x: 0, y: tagY, width: width, height: rowHeight)
            layoutTags(clipWidth: width)
            footerHeight = tagTopPadding + rowHeight + tagBottomPadding
        }

        let contentHeight = max(0, height - footerHeight)
        let textWidth = max(0, width - inset * 2)
        let sizeChanged = abs(textWidth - lastTextWidth) > 0.5 || abs(contentHeight - lastContentHeight) > 0.5
        if textDirty || sizeChanged {
            lastTextWidth = textWidth
            lastContentHeight = contentHeight
            textDirty = false
            let layout = Self.textLayout(
                entry: entry,
                query: query,
                isCompact: isCompact,
                showsCaption: cachedShowsCaption,
                textWidth: textWidth,
                contentHeight: contentHeight,
                isDark: isDark
            )
            if entry.hasPreview {
                imageClipLayer.frame = CGRect(x: 0, y: 0, width: width, height: layout.imageHeight)
            }
            textLayer.frame = CGRect(x: inset, y: layout.textY, width: textWidth, height: layout.textHeight)
            textLayer.contentsScale = displayScale
            textLayer.update(lines: layout.lines)
            if entry.hasPreview {
                layoutImageLayers()
            }
        } else if entry.hasPreview {
            layoutImageLayers()
        }
    }

    private func configureTags(for entry: GridCard, activeTag: String?) {
        guard !entry.tags.isEmpty else {
            tagSlots = []
            tagContentWidth = 0
            return
        }
        let topics = entry.topics
        let ordered: [String]
        if let activeTag, topics.contains(activeTag) {
            ordered = GridCard.ordered(entry.tags, picked: activeTag, keepingLeading: entry.tags.count > topics.count)
        } else {
            ordered = entry.tags
        }

        var slots: [TagSlot] = []
        slots.reserveCapacity(ordered.count)
        var x = inset
        let rowH = tagRowHeight
        let chipH = chipHeight
        let spacing = tagSpacing
        for tag in ordered {
            let isChip = topics.contains(tag)
            let cached = TagLineCache.item(tag: tag, isChip: isChip, isCompact: isCompact, isDark: isDark)
            let width = isChip ? ceil(cached.width) + Self.chipHorizontalPadding * 2 : ceil(cached.width)
            let rect = CGRect(x: x, y: (rowH - chipH) / 2, width: width, height: chipH)
            slots.append(TagSlot(name: tag, isChip: isChip, frame: rect, cached: cached))
            x += width + spacing
        }
        let total = slots.isEmpty ? 0 : (x - spacing + inset)
        tagSlots = slots
        tagContentWidth = ceil(total)
    }

    private func layoutTags(clipWidth: CGFloat) {
        if abs(clipWidth - lastTagClipWidth) > 0.5 {
            lastTagClipWidth = clipWidth
            tagsDirty = true
        }
        let rowH = tagRowHeight
        let maxOffset = isCompact ? 0 : max(0, tagContentWidth - clipWidth)
        if tagScrollOffset > maxOffset {
            tagScrollOffset = maxOffset
        }
        let layerWidth = isCompact ? min(max(tagContentWidth, 0), clipWidth) : max(tagContentWidth, clipWidth)
        tagLayer.frame = CGRect(x: -tagScrollOffset, y: 0, width: layerWidth, height: rowH)
        leadingFadeLayer.frame = CGRect(x: 0, y: 0, width: max(0, inset - 4), height: rowH)
        trailingFadeLayer.frame = CGRect(x: max(0, clipWidth - (inset + 6)), y: 0, width: inset + 6, height: rowH)
        updateTagFadeVisibility(clipWidth: clipWidth)

        if tagsDirty {
            tagsDirty = false
            let colors = CardColors.forMode(isDark: isDark)
            let drawItems = tagSlots.compactMap { slot -> CardTagLayer.Item? in
                if isCompact, slot.frame.minX > clipWidth { return nil }
                return CardTagLayer.Item(
                    frame: slot.frame,
                    isChip: slot.isChip,
                    line: slot.cached.line,
                    ascent: slot.cached.ascent,
                    descent: slot.cached.descent
                )
            }
            tagLayer.contentsScale = displayScale
            tagLayer.update(
                items: drawItems,
                chipColor: colors.chip,
                chipPadding: Self.chipHorizontalPadding,
                chipCornerRadius: Self.chipCornerRadius
            )
        }
    }

    private func updateTagScrollPosition() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tagLayer.frame.origin.x = -tagScrollOffset
        updateTagFadeVisibility(clipWidth: tagClipLayer.bounds.width)
        CATransaction.commit()
    }

    private func updateTagFadeVisibility(clipWidth: CGFloat) {
        if isCompact {
            leadingFadeLayer.isHidden = true
            trailingFadeLayer.isHidden = tagContentWidth <= clipWidth + 0.5
        } else {
            let canScroll = tagContentWidth > clipWidth + 0.5
            leadingFadeLayer.isHidden = !(canScroll && tagScrollOffset > 0.5)
            trailingFadeLayer.isHidden = !(canScroll && tagScrollOffset + clipWidth < tagContentWidth - 0.5)
        }
    }

    private func loadImage(for entry: GridCard, pictures: PhoneGridPictures) {
        guard let name = entry.image else {
            cancelImage()
            return
        }
        let maxSide = Self.thumbnailSize(for: entry, compact: isCompact)
        if loadedName == name, loadedMaxSide == maxSide, loadedImage != nil {
            return
        }
        imageTask?.cancel()
        imageTask = nil
        loadedName = name
        loadedMaxSide = maxSide
        if let cached = ImageCache.image(for: name, maxSide: maxSide) {
            setImage(cached)
            return
        }
        setImage(nil)
        let fetchImage = pictures.fetchImage
        imageTask = Task { [weak self] in
            let made = await ImageCache.load(name, maxSide: maxSide) { await fetchImage(name, maxSide) }
            guard !Task.isCancelled, let self, self.loadedName == name, self.loadedMaxSide == maxSide else { return }
            self.setImage(made)
        }
    }

    private func cancelImage() {
        imageTask?.cancel()
        imageTask = nil
        loadedName = nil
        loadedMaxSide = 0
        setImage(nil)
    }

    private func setImage(_ image: CGImage?) {
        loadedImage = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        layoutImageLayers()
        CATransaction.commit()
    }

    private func layoutFormat(in host: CGRect) {
        guard let format = entry?.format, let label = BadgeImages.format(format, isDark: isDark, scale: displayScale) else {
            formatLayer.contents = nil
            return
        }
        formatLayer.contentsScale = displayScale
        formatLayer.contents = label.image
        formatLayer.frame = CGRect(
            origin: CGPoint(x: Self.formatInset, y: host.height - Self.formatInset - label.size.height), size: label.size
        )
    }

    private func layoutImageLayers() {
        let host = imageClipLayer.bounds
        dimLayer.frame = host
        dividerLayer.frame = CGRect(x: 0, y: max(0, host.height - 1), width: host.width, height: 1)
        layoutFormat(in: host)
        guard let image = loadedImage, host.width > 0, host.height > 0, image.width > 0, image.height > 0 else {
            imageLayer.frame = .zero
            return
        }
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let scale = max(host.width / imageWidth, host.height / imageHeight)
        let drawWidth = imageWidth * scale
        let drawHeight = imageHeight * scale
        let startsAtLeft = entry?.format.map { $0 != "PDF" } ?? false
        imageLayer.frame = CGRect(x: startsAtLeft ? 0 : (host.width - drawWidth) / 2, y: 0, width: drawWidth, height: drawHeight)
    }

    private static func textLayout(
        entry: GridCard,
        query: String,
        isCompact: Bool,
        showsCaption: Bool,
        textWidth: CGFloat,
        contentHeight: CGFloat,
        isDark: Bool
    ) -> CardTextLayoutCache.Entry {
        let key = CardTextLayoutCache.Key(
            id: entry.id,
            title: entry.title,
            excerpt: !entry.hasPreview || showsCaption ? entry.excerpt : "",
            query: !entry.hasPreview || showsCaption ? query : "",
            hasPreview: entry.hasPreview,
            isTall: entry.isTall,
            isCompact: isCompact,
            showsCaption: showsCaption,
            textWidth: Int((textWidth * 2).rounded()),
            contentHeight: entry.hasPreview || isCompact ? Int((contentHeight * 2).rounded()) : 0,
            isDark: isDark
        )
        if let cached = CardTextLayoutCache.get(key) {
            return cached
        }
        let colors = CardColors.forMode(isDark: isDark)
        let titleFont = isCompact ? compactTitleFont : listTitleFont
        let titleLineHeight = isCompact ? compactTitleLineHeight : listTitleLineHeight
        let titleAttr = NSAttributedString(
            string: entry.title,
            attributes: [
                .font: titleFont,
                .kern: -0.2,
                .foregroundColor: colors.inkUI,
            ]
        )

        let built: CardTextLayoutCache.Entry
        if !entry.hasPreview {
            let inset: CGFloat = isCompact ? 14 : 18
            let gap: CGFloat = isCompact ? 7 : 8
            let excerptFont = isCompact ? compactExcerptFont : listExcerptFont
            let excerptRawLineHeight = isCompact ? compactExcerptRawLineHeight : listExcerptRawLineHeight
            let excerptSpacing: CGFloat = 4
            let excerptStep = excerptRawLineHeight + excerptSpacing
            let titleLines = makeLines(
                from: titleAttr,
                width: textWidth,
                maxLines: 2,
                lineHeight: titleLineHeight,
                lineSpacing: 0,
                ascent: ceil(titleFont.ascender),
                startY: 0
            )
            var drawn = titleLines.lines
            let usedHeight: CGFloat
            if !entry.excerpt.isEmpty {
                let excerptStartY = titleLines.height + gap
                let maxLines: Int
                if isCompact {
                    let areaHeight = max(0, contentHeight - inset - 4)
                    let remaining = max(0, areaHeight - excerptStartY)
                    maxLines = remaining >= excerptRawLineHeight ? max(1, Int((remaining + excerptSpacing) / excerptStep)) : 0
                } else {
                    maxLines = 3
                }
                if maxLines > 0 {
                    let excerptAttr = excerptString(entry.excerpt, query: query, font: excerptFont, colors: colors)
                    let excerptLines = makeLines(
                        from: excerptAttr,
                        width: textWidth,
                        maxLines: maxLines,
                        lineHeight: excerptRawLineHeight,
                        lineSpacing: excerptSpacing,
                        ascent: ceil(excerptFont.ascender),
                        startY: excerptStartY
                    )
                    drawn.append(contentsOf: excerptLines.lines)
                    usedHeight = excerptLines.height > 0 ? excerptStartY + excerptLines.height : titleLines.height
                } else {
                    usedHeight = titleLines.height
                }
            } else {
                usedHeight = titleLines.height
            }
            let clampedHeight = isCompact ? min(max(0, contentHeight - inset - 4), usedHeight) : usedHeight
            built = CardTextLayoutCache.Entry(lines: drawn, textY: inset, textHeight: clampedHeight, imageHeight: 0)
        } else {
            let topPad: CGFloat = isCompact ? 10 : 12
            let bottomPad: CGFloat = 2
            let titleLines = makeLines(
                from: titleAttr,
                width: textWidth,
                maxLines: 1,
                lineHeight: titleLineHeight,
                lineSpacing: 0,
                ascent: ceil(titleFont.ascender),
                startY: 0
            )
            let titleHeight = max(titleLines.height, titleLineHeight)
            var drawn = titleLines.lines
            var textBlockHeight = titleHeight
            if showsCaption {
                let captionFont = isCompact ? compactCaptionFont : listCaptionFont
                let captionRawLineHeight = isCompact ? compactCaptionRawLineHeight : listCaptionRawLineHeight
                let captionSpacing: CGFloat = 2.5
                let captionMaxLines = entry.isTall ? (isCompact ? 4 : 3) : 2
                let captionAttr = excerptString(entry.excerpt, query: query, font: captionFont, colors: colors)
                let captionLines = makeLines(
                    from: captionAttr,
                    width: textWidth,
                    maxLines: captionMaxLines,
                    lineHeight: captionRawLineHeight,
                    lineSpacing: captionSpacing,
                    ascent: ceil(captionFont.ascender),
                    startY: titleHeight + 4
                )
                if !captionLines.lines.isEmpty {
                    drawn.append(contentsOf: captionLines.lines)
                    textBlockHeight = titleHeight + 4 + captionLines.height
                }
            }
            let imageHeight = max(0, contentHeight - topPad - textBlockHeight - bottomPad)
            let textY = imageHeight + topPad
            built = CardTextLayoutCache.Entry(
                lines: drawn,
                textY: textY,
                textHeight: textBlockHeight,
                imageHeight: imageHeight
            )
        }

        CardTextLayoutCache.set(built, for: key)
        return built
    }

    private static func makeLines(
        from attr: NSAttributedString,
        width: CGFloat,
        maxLines: Int,
        lineHeight: CGFloat,
        lineSpacing: CGFloat,
        ascent: CGFloat,
        startY: CGFloat
    ) -> (lines: [CardTextLayer.DrawnLine], height: CGFloat) {
        let length = attr.length
        guard length > 0, width > 1, maxLines > 0 else { return ([], 0) }
        let typesetter = CTTypesetterCreateWithAttributedString(attr)
        var lines: [CardTextLayer.DrawnLine] = []
        lines.reserveCapacity(maxLines)
        var offset = 0
        var lineIndex = 0
        while offset < length, lineIndex < maxLines {
            let count = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
            guard count > 0 else { break }
            let isLast = lineIndex == maxLines - 1
            let line: CTLine
            if isLast, offset + count < length {
                let remaining = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: length - offset))
                let attrs = attr.attributes(at: min(offset + count - 1, length - 1), effectiveRange: nil)
                let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
                line = CTLineCreateTruncatedLine(remaining, Double(width), .end, token)
                    ?? CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
            } else {
                line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
            }
            let top = startY + CGFloat(lineIndex) * (lineHeight + lineSpacing)
            lines.append(CardTextLayer.DrawnLine(line: line, x: 0, baselineFromTop: top + ascent))
            offset += count
            lineIndex += 1
        }
        let totalHeight = lines.isEmpty ? 0 : CGFloat(lines.count) * lineHeight + CGFloat(lines.count - 1) * lineSpacing
        return (lines, totalHeight)
    }

    private static func excerptString(_ text: String, query: String, font: UIFont, colors: CardColors) -> NSAttributedString {
        let words = query.split(whereSeparator: \.isWhitespace).filter { $0.count > 1 }
        if words.isEmpty {
            return NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: colors.grayUI]
            )
        }
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: colors.grayUI]
        )
        let source = text as NSString
        let full = NSRange(location: 0, length: source.length)
        for word in words {
            let term = String(word)
            var search = full
            while search.length > 0 {
                let found = source.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: search)
                if found.location == NSNotFound { break }
                attributed.addAttribute(.foregroundColor, value: colors.inkUI, range: found)
                let next = found.location + found.length
                search = NSRange(location: next, length: full.length - next)
            }
        }
        return attributed
    }
}
#endif
