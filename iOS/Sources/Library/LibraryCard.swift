import CoreText
import os
import QuartzCore
import RiverDesign
import RiverImages
import RiverLibrary
import RiverUI
import UIKit

@MainActor
final class LibraryCardView: UIView, UIGestureRecognizerDelegate {
    private struct TagSlot {
        let name: String
        let isChip: Bool
        let frame: CGRect
        let cached: TagLineCache.Item
    }

    static let cornerRadius: CGFloat = 14
    private static let badgeSide: CGFloat = 24
    private static let badgeOffset: CGFloat = 6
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
    private let textLayer = CardTextLayer()
    private let tagClipLayer = CALayer()
    private let tagLayer = CardTagLayer()
    private let leadingFadeLayer = CAGradientLayer()
    private let trailingFadeLayer = CAGradientLayer()
    private let selectionRing = CALayer()
    private let pinLayer = CALayer()
    private let selectionBadgeLayer = CALayer()
    private let tagPanRecognizer = UIPanGestureRecognizer()

    private var entry: LibraryEntry?
    private var isCompact = true
    private var library: Library?
    private var query = ""
    private var activeTag: String?
    private var isSelectedCard = false
    private var hasSelection = false
    private var onPick: (String) -> Void = { _ in }

    private var loadedFile: FileID?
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

    static func thumbnailSize(for entry: LibraryEntry, compact: Bool) -> Int {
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

    static func showsCaption(for entry: LibraryEntry) -> Bool {
        entry.isSnippet && entry.excerpt.split { !$0.isLetter }.filter { $0.count >= 2 }.count >= 4
    }

    static func measureListHeight(for entry: LibraryEntry, query: String, cardWidth: CGFloat, isDark: Bool) -> CGFloat {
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
        if entry.hasPreview, loadedImage == nil, let library {
            loadImage(for: entry, library: library)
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
        entry: LibraryEntry,
        isCompact: Bool,
        library: Library,
        query: String,
        activeTag: String?,
        isSelected: Bool,
        hasSelection: Bool,
        pick: @escaping (String) -> Void
    ) {
        self.library = library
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
            loadImage(for: entry, library: library)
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

    @objc private func handleTagPan(_ gesture: UIPanGestureRecognizer) {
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

    private func configureTags(for entry: LibraryEntry, activeTag: String?) {
        guard !entry.tags.isEmpty else {
            tagSlots = []
            tagContentWidth = 0
            return
        }
        let topics = entry.topics
        let ordered: [String]
        if let activeTag, topics.contains(activeTag) {
            ordered = TagNames.ordered(entry.tags, picked: activeTag, keepingLeading: entry.tags.count > topics.count)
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

    private func loadImage(for entry: LibraryEntry, library: Library) {
        guard let file = entry.picture?.file else {
            cancelImage()
            return
        }
        let maxSide = Self.thumbnailSize(for: entry, compact: isCompact)
        if loadedFile == file, loadedMaxSide == maxSide, loadedImage != nil {
            return
        }
        imageTask?.cancel()
        imageTask = nil
        loadedFile = file
        loadedMaxSide = maxSide
        if let cached = ImageCache.image(for: file, maxSide: maxSide) {
            setImage(cached)
            return
        }
        setImage(nil)
        imageTask = Task { [weak self] in
            let made = await ImageCache.load(file: file, maxSide: maxSide, from: library)
            guard !Task.isCancelled, let self, self.loadedFile == file, self.loadedMaxSide == maxSide else { return }
            self.setImage(made)
        }
    }

    private func cancelImage() {
        imageTask?.cancel()
        imageTask = nil
        loadedFile = nil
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

    private func layoutImageLayers() {
        let host = imageClipLayer.bounds
        dimLayer.frame = host
        dividerLayer.frame = CGRect(x: 0, y: max(0, host.height - 1), width: host.width, height: 1)
        guard let image = loadedImage, host.width > 0, host.height > 0, image.width > 0, image.height > 0 else {
            imageLayer.frame = .zero
            return
        }
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let scale = max(host.width / imageWidth, host.height / imageHeight)
        let drawWidth = imageWidth * scale
        let drawHeight = imageHeight * scale
        imageLayer.frame = CGRect(x: (host.width - drawWidth) / 2, y: 0, width: drawWidth, height: drawHeight)
    }

    private static func textLayout(
        entry: LibraryEntry,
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

@MainActor
private struct CardColors {
    let card: CGColor
    let cardClear: CGColor
    let line: CGColor
    let chip: CGColor
    let dim: CGColor
    let ink: CGColor
    let inkUI: UIColor
    let grayUI: UIColor
    let bodyUI: UIColor

    private static let light = make(isDark: false)
    private static let dark = make(isDark: true)

    static func forMode(isDark: Bool) -> CardColors {
        isDark ? dark : light
    }

    private static func make(isDark: Bool) -> CardColors {
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let cardUI = Palette.cardColor.resolvedColor(with: traits)
        let inkUI = Palette.inkColor.resolvedColor(with: traits)
        let grayUI = Palette.grayColor.resolvedColor(with: traits)
        let bodyUI = Palette.bodyColor.resolvedColor(with: traits)
        let lineUI = Palette.lineColor.resolvedColor(with: traits)
        let chipUI = Palette.chipColor.resolvedColor(with: traits)
        let dimUI = Palette.dimColor.resolvedColor(with: traits)
        return CardColors(
            card: cardUI.cgColor,
            cardClear: cardUI.withAlphaComponent(0).cgColor,
            line: lineUI.cgColor,
            chip: chipUI.cgColor,
            dim: dimUI.cgColor,
            ink: inkUI.cgColor,
            inkUI: inkUI,
            grayUI: grayUI,
            bodyUI: bodyUI
        )
    }
}

@MainActor
private enum CardTextLayoutCache {
    struct Key: Hashable {
        let id: Item.ID
        let title: String
        let excerpt: String
        let query: String
        let hasPreview: Bool
        let isTall: Bool
        let isCompact: Bool
        let showsCaption: Bool
        let textWidth: Int
        let contentHeight: Int
        let isDark: Bool
    }

    struct Entry {
        let lines: [CardTextLayer.DrawnLine]
        let textY: CGFloat
        let textHeight: CGFloat
        let imageHeight: CGFloat
    }

    private static let limit = 1200
    private static var cache: [Key: Entry] = [:]

    static func get(_ key: Key) -> Entry? {
        cache[key]
    }

    static func set(_ item: Entry, for key: Key) {
        if cache.count >= limit {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = item
    }

    static func trim() {
        if cache.count > 240 {
            cache.removeAll(keepingCapacity: false)
        }
    }

    static func clear() {
        cache.removeAll(keepingCapacity: false)
    }
}

@MainActor
private enum TagLineCache {
    struct Item {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
    }

    private struct Key: Hashable {
        let tag: String
        let isChip: Bool
        let isCompact: Bool
        let isDark: Bool
    }

    private static let compactFont = UIFont.systemFont(ofSize: 11, weight: .medium)
    private static let listFont = UIFont.systemFont(ofSize: 12, weight: .medium)
    private static var cache: [Key: Item] = [:]

    static func trim() {
        if cache.count > 256 {
            cache.removeAll(keepingCapacity: false)
        }
    }

    static func clear() {
        cache.removeAll(keepingCapacity: false)
    }

    static func item(tag: String, isChip: Bool, isCompact: Bool, isDark: Bool) -> Item {
        let key = Key(tag: tag, isChip: isChip, isCompact: isCompact, isDark: isDark)
        if let existing = cache[key] {
            return existing
        }
        if cache.count > 1024 {
            cache.removeAll(keepingCapacity: true)
        }
        let colors = CardColors.forMode(isDark: isDark)
        let font = isCompact ? compactFont : listFont
        let attr = NSAttributedString(
            string: isChip ? "#\(tag)" : tag,
            attributes: [.font: font, .foregroundColor: isChip ? colors.bodyUI : colors.grayUI]
        )
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let made = Item(line: line, width: width, ascent: ascent, descent: descent)
        cache[key] = made
        return made
    }
}

@MainActor
private enum BadgeImages {
    private struct Key: Hashable {
        let isDark: Bool
        let scale: Int
    }

    private static var pins: [Key: CGImage] = [:]
    private static var selections: [Key: CGImage] = [:]

    static func clear() {
        pins.removeAll()
        selections.removeAll()
    }

    static func pin(isDark: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = Key(isDark: isDark, scale: s)
        if let cached = pins[key] { return cached }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let raised = UIColor(Palette.raised).resolvedColor(with: traits)
        let edge = UIColor(Palette.edge).resolvedColor(with: traits)
        let ink = Palette.inkColor.resolvedColor(with: traits)
        let image = render(side: 24, scale: CGFloat(s)) { ctx, rect in
            raised.setFill()
            UIBezierPath(ovalIn: rect).fill()
            edge.setStroke()
            let stroke = UIBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            stroke.lineWidth = 1
            stroke.stroke()
            let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            if let glyph = UIImage(systemName: "pin.fill", withConfiguration: config)?.withTintColor(ink, renderingMode: .alwaysOriginal) {
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: .pi / 4)
                let size = glyph.size
                glyph.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
                ctx.restoreGState()
            }
        }
        if let image { pins[key] = image }
        return image
    }

    static func selection(isDark: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = Key(isDark: isDark, scale: s)
        if let cached = selections[key] { return cached }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let ink = Palette.inkColor.resolvedColor(with: traits)
        let page = Palette.pageColor.resolvedColor(with: traits)
        let image = render(side: 24, scale: CGFloat(s)) { _, rect in
            ink.setFill()
            UIBezierPath(ovalIn: rect).fill()
            page.setStroke()
            let stroke = UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            stroke.lineWidth = 2
            stroke.stroke()
            let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
            if let glyph = UIImage(systemName: "checkmark", withConfiguration: config)?.withTintColor(page, renderingMode: .alwaysOriginal) {
                let size = glyph.size
                glyph.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
        if let image { selections[key] = image }
        return image
    }

    private static func render(side: CGFloat, scale: CGFloat, draw: (CGContext, CGRect) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let image = renderer.image { context in
            draw(context.cgContext, CGRect(x: 0, y: 0, width: side, height: side))
        }
        return image.cgImage
    }
}

private final class CardTextLayer: CALayer {
    struct DrawnLine: @unchecked Sendable {
        let line: CTLine
        let x: CGFloat
        let baselineFromTop: CGFloat
    }

    private let state = OSAllocatedUnfairLock(initialState: [DrawnLine]())

    override init() {
        super.init()
        drawsAsynchronously = false
        contentsFormat = .RGBA8Uint
        isOpaque = false
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func update(lines: [DrawnLine]) {
        state.withLock { $0 = lines }
        setNeedsDisplay()
    }

    func clearBacking() {
        contents = nil
    }

    override func draw(in ctx: CGContext) {
        let lines = state.withLock { $0 }
        guard !lines.isEmpty else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for item in lines {
            ctx.textPosition = CGPoint(x: item.x, y: item.baselineFromTop)
            CTLineDraw(item.line, ctx)
        }
    }
}

private final class CardTagLayer: CALayer {
    struct Item: @unchecked Sendable {
        let frame: CGRect
        let isChip: Bool
        let line: CTLine
        let ascent: CGFloat
        let descent: CGFloat
    }

    private struct State: @unchecked Sendable {
        var items: [Item] = []
        var chipColor: CGColor?
        var chipPadding: CGFloat = 7
        var chipCornerRadius: CGFloat = 6
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    override init() {
        super.init()
        drawsAsynchronously = false
        contentsFormat = .RGBA8Uint
        isOpaque = false
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func update(items: [Item], chipColor: CGColor, chipPadding: CGFloat, chipCornerRadius: CGFloat) {
        state.withLock {
            $0.items = items
            $0.chipColor = chipColor
            $0.chipPadding = chipPadding
            $0.chipCornerRadius = chipCornerRadius
        }
        setNeedsDisplay()
    }

    func clearBacking() {
        contents = nil
    }

    override func draw(in ctx: CGContext) {
        let snapshot = state.withLock { $0 }
        guard !snapshot.items.isEmpty else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        if let chipColor = snapshot.chipColor {
            ctx.setFillColor(chipColor)
            for item in snapshot.items where item.isChip {
                let path = CGPath(
                    roundedRect: item.frame,
                    cornerWidth: snapshot.chipCornerRadius,
                    cornerHeight: snapshot.chipCornerRadius,
                    transform: nil
                )
                ctx.addPath(path)
                ctx.fillPath()
            }
        }
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for item in snapshot.items {
            let textHeight = item.ascent + item.descent
            let baseline = item.frame.minY + (item.frame.height - textHeight) / 2 + item.ascent
            let x = item.isChip ? item.frame.minX + snapshot.chipPadding : item.frame.minX
            ctx.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(item.line, ctx)
        }
    }
}
