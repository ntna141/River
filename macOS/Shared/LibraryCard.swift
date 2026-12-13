import AppKit
import CoreText
import os
import QuartzCore
import RiverCore
import RiverKit
import SwiftUI

@MainActor
final class LibraryCardView: NSView {
    enum Drag {
        case began(NSPoint)
        case moved(NSPoint)
        case ended
    }

    struct MenuTag {
        let name: String
        let state: NSControl.StateValue
    }

    struct MenuState {
        let isBatch: Bool
        let deleteTitle: String
        let removeTag: String?
        let tags: [MenuTag]

        static func make(
            for entry: LibraryEntry,
            selected: Set<Item.ID> = [],
            byID: [Item.ID: LibraryEntry] = [:],
            activeTag: String? = nil,
            userTags: [String]
        ) -> MenuState {
            let isBatch = selected.contains(entry.id) && selected.count > 1
            let targets = isBatch ? selected.compactMap { byID[$0] } : [entry]
            let removeTag = activeTag.flatMap { active in
                userTags.contains(active) && targets.contains { $0.topics.contains(active) } ? active : nil
            }
            let tags = userTags.map { name -> MenuTag in
                let count = targets.filter { $0.topics.contains(name) }.count
                let state: NSControl.StateValue = count == 0 ? .off : count == targets.count ? .on : .mixed
                return MenuTag(name: name, state: state)
            }
            let deleteTitle = isBatch ? "Delete \(selected.count) Items" : "Delete"
            return MenuState(isBatch: isBatch, deleteTitle: deleteTitle, removeTag: removeTag, tags: tags)
        }
    }

    private struct TagSlot {
        let name: String
        let isChip: Bool
        let frame: CGRect
        let cached: TagLineCache.Item
    }

    private static let dragSlack: CGFloat = 4
    private static let cornerRadius: CGFloat = 14
    private static let horizontalInset: CGFloat = 20
    private static let bottomInset: CGFloat = 10
    private static let tagBarHeight: CGFloat = 24
    private static let tagSpacing: CGFloat = 10
    private static let chipSpacing: CGFloat = 5
    private static let chipHeight: CGFloat = 20
    private static let chipPadding: CGFloat = 7
    private static let pinReach: CGFloat = 5
    private static let badgeSide: CGFloat = 34
    private static let badgeCircle: CGFloat = 22
    private static let tagFadeWidth: CGFloat = 14
    private static let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    private static let excerptFont = NSFont.systemFont(ofSize: 13)
    private static let tagFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let titleLineHeight = ceil(titleFont.ascender - titleFont.descender + titleFont.leading)
    private static let excerptRawLineHeight = ceil(excerptFont.ascender - excerptFont.descender + excerptFont.leading)
    private static let excerptLineHeight = excerptRawLineHeight + 4
    private static let noActions: [String: CAAction] = [
        "contents": NSNull(),
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "backgroundColor": NSNull(),
        "borderColor": NSNull(),
        "hidden": NSNull(),
        "opacity": NSNull(),
        "colors": NSNull(),
    ]

    override class var isCompatibleWithResponsiveScrolling: Bool { true }
    override var isFlipped: Bool { true }

    private let bodyLayer = CALayer()
    private let contentLayer = CALayer()
    private let imageClipLayer = CALayer()
    private let imageLayer = CALayer()
    private let dimLayer = CALayer()
    private let dividerLayer = CALayer()
    private let textLayer = CardTextLayer()
    private let tagClipLayer = CALayer()
    private let tagLayer = CardTagLayer()
    private let leadingFadeLayer = CAGradientLayer()
    private let trailingFadeLayer = CAGradientLayer()
    private let pressFillLayer = CALayer()
    private let pressRimLayer = CALayer()
    private let selectionRing = CALayer()
    private let pinLayer = CALayer()
    private let selectionBadgeLayer = CALayer()
    private var spinner: NSProgressIndicator?

    private var entry: LibraryEntry?
    private var fetchImage: (@Sendable (FileID, Int) async -> CGImage?)?
    private var query = ""
    private var pickedTag: String?
    private var isLoading = false
    private var isSelected = false
    private var hasSelection = false
    private var showsPin = true
    private var onOpen: () -> Void = {}
    private var onOpenBeside: (() -> Void)?
    private var onSelect: () -> Void = {}
    private var onPick: (String) -> Void = { _ in }
    private var onPin: () -> Void = {}
    private var onDrag: ((Drag) -> Void)?
    private var onDelete: () -> Void = {}
    private var onToggleTag: (String, Bool) -> Void = { _, _ in }
    private var onCopyText: () -> Void = {}
    private var onCopyImage: () -> Void = {}
    private var onCopyLink: () -> Void = {}
    private var menuState: () -> MenuState = { MenuState(isBatch: false, deleteTitle: "Delete", removeTag: nil, tags: []) }

    private var loadedKey: String?
    private var loadedImage: CGImage?
    private var imageTask: Task<Void, Never>?
    private var iconTask: Task<Void, Never>?
    private var isPressing = false
    private var isPressedIn = false
    private var isPressingPin = false
    private var isPinHighlighted = false
    private var isPinPointed = false
    private var canSelect = true
    private var pressedTagName: String?
    private var isHovered = false
    private var isDragging = false
    private enum PressIntent {
        case open
        case openBeside
        case select
    }

    private var pressIntent: PressIntent = .open
    private var pressPoint = NSPoint.zero

    private var isDark = false
    private var backingScale: CGFloat = 2
    private var tagSlots: [TagSlot] = []
    private var tagContentWidth: CGFloat = 0
    private var tagScrollOffset: CGFloat = 0
    private var isScrollingTags = false
    private var hasExpandedTags = false
    private var lastTextWidth: CGFloat = -1
    private var lastTextHeight: CGFloat = -1
    private var lastTagClipWidth: CGFloat = -1
    private var textDirty = true
    private var tagsDirty = true
    private var cachedShowsCaption = false
    var inset = LibraryCardView.horizontalInset {
        didSet {
            guard inset != oldValue else { return }
            textDirty = true
            needsLayout = true
        }
    }
    private var originIconImage: CGImage?

    static func trimCaches() {
        CardTextLayoutCache.trim()
        TagLineCache.trim()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.actions = Self.noActions

        bodyLayer.cornerRadius = Self.cornerRadius
        bodyLayer.cornerCurve = .continuous
        bodyLayer.masksToBounds = true
        bodyLayer.borderWidth = 1
        bodyLayer.actions = Self.noActions
        layer?.addSublayer(bodyLayer)

        contentLayer.actions = Self.noActions
        bodyLayer.addSublayer(contentLayer)

        imageClipLayer.isGeometryFlipped = true
        imageClipLayer.masksToBounds = true
        imageClipLayer.actions = Self.noActions
        imageLayer.contentsGravity = .resize
        imageLayer.actions = Self.noActions
        dimLayer.actions = Self.noActions
        dividerLayer.actions = Self.noActions
        imageClipLayer.addSublayer(imageLayer)
        imageClipLayer.addSublayer(dimLayer)
        imageClipLayer.addSublayer(dividerLayer)
        contentLayer.addSublayer(imageClipLayer)

        textLayer.isGeometryFlipped = true
        textLayer.actions = Self.noActions
        contentLayer.addSublayer(textLayer)

        tagClipLayer.masksToBounds = true
        tagClipLayer.actions = Self.noActions
        tagLayer.isGeometryFlipped = true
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

        pressFillLayer.opacity = 0
        pressFillLayer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull()]
        bodyLayer.addSublayer(pressFillLayer)

        pressRimLayer.opacity = 0
        pressRimLayer.borderWidth = 1
        pressRimLayer.cornerRadius = Self.cornerRadius
        pressRimLayer.cornerCurve = .continuous
        pressRimLayer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "borderColor": NSNull()]
        bodyLayer.addSublayer(pressRimLayer)

        selectionRing.borderWidth = 2
        selectionRing.cornerRadius = Self.cornerRadius
        selectionRing.cornerCurve = .continuous
        selectionRing.isHidden = true
        selectionRing.actions = Self.noActions
        bodyLayer.addSublayer(selectionRing)

        pinLayer.isGeometryFlipped = true
        pinLayer.isHidden = true
        pinLayer.actions = Self.noActions
        layer?.addSublayer(pinLayer)

        selectionBadgeLayer.isGeometryFlipped = true
        selectionBadgeLayer.isHidden = true
        selectionBadgeLayer.actions = Self.noActions
        layer?.addSublayer(selectionBadgeLayer)

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    override var fittingSize: NSSize { bounds.size }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelImage()
        iconTask?.cancel()
        iconTask = nil
        isPressing = false
        isPressedIn = false
        isPressingPin = false
        isPinHighlighted = false
        isPinPointed = false
        pressedTagName = nil
        isHovered = false
        isDragging = false
        pressIntent = .open
        isSelected = false
        hasSelection = false
        tagScrollOffset = 0
        isScrollingTags = false
        hasExpandedTags = false
        showFace(animated: false)
        setLifted(false)
        applySelection()
        applyPin()
    }

    func didEndDisplaying() {
        cancelImage()
        iconTask?.cancel()
        iconTask = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.clearBacking()
        tagLayer.clearBacking()
        CATransaction.commit()
    }

    func willDisplay() {
        guard let entry else { return }
        if entry.kind == .screen, loadedImage == nil, let fetchImage {
            loadImage(for: entry, fetch: fetchImage)
        }
        if textLayer.contents == nil, !textLayer.isHidden, !textLayer.frame.isEmpty {
            textLayer.setNeedsDisplay()
        }
        if tagLayer.contents == nil, !tagClipLayer.isHidden, !tagLayer.frame.isEmpty {
            tagLayer.setNeedsDisplay()
        }
    }

    func configure(
        entry: LibraryEntry, library: Library, query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool, showsPin: Bool = true, canSelect: Bool = true,
        open: @escaping () -> Void, openBeside: (() -> Void)? = nil,
        select: @escaping () -> Void,
        pick: @escaping (String) -> Void, pin: @escaping () -> Void,
        drag: ((Drag) -> Void)?, delete: @escaping () -> Void,
        toggleTag: @escaping (String, Bool) -> Void,
        copyText: @escaping () -> Void, copyImage: @escaping () -> Void, copyLink: @escaping () -> Void,
        menuState: @escaping () -> MenuState
    ) {
        configure(
            entry: entry,
            fetchImage: { file, maxSide in try? await library.thumbnail(of: file, maxSide: maxSide) },
            query: query, tag: tag, isLoading: isLoading,
            isSelected: isSelected, hasSelection: hasSelection, showsPin: showsPin, canSelect: canSelect,
            open: open, openBeside: openBeside, select: select,
            pick: pick, pin: pin, drag: drag, delete: delete,
            toggleTag: toggleTag, copyText: copyText, copyImage: copyImage, copyLink: copyLink, menuState: menuState
        )
    }

    func configure(
        entry: LibraryEntry,
        fetchImage: @escaping @Sendable (FileID, Int) async -> CGImage?,
        query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool, showsPin: Bool = true, canSelect: Bool = true,
        open: @escaping () -> Void, openBeside: (() -> Void)? = nil,
        select: @escaping () -> Void,
        pick: @escaping (String) -> Void, pin: @escaping () -> Void,
        drag: ((Drag) -> Void)?, delete: @escaping () -> Void,
        toggleTag: @escaping (String, Bool) -> Void,
        copyText: @escaping () -> Void, copyImage: @escaping () -> Void, copyLink: @escaping () -> Void,
        menuState: @escaping () -> MenuState
    ) {
        self.fetchImage = fetchImage
        onOpen = open
        onOpenBeside = openBeside
        onSelect = select
        onPick = pick
        onPin = pin
        onDrag = drag
        onDelete = delete
        onToggleTag = toggleTag
        onCopyText = copyText
        onCopyImage = copyImage
        onCopyLink = copyLink
        self.menuState = menuState

        let selectionChanged = isSelected != self.isSelected || hasSelection != self.hasSelection || showsPin != self.showsPin
        self.isSelected = isSelected
        self.hasSelection = hasSelection
        self.showsPin = showsPin
        self.canSelect = canSelect
        if selectionChanged {
            applySelection()
            applyPin()
        }

        let contentChanged = entry != self.entry || query != self.query || tag != self.pickedTag || isLoading != self.isLoading
        self.entry = entry
        self.query = query
        self.pickedTag = tag
        self.isLoading = isLoading

        guard contentChanged else {
            willDisplay()
            return
        }

        tagScrollOffset = 0
        isScrollingTags = false
        hasExpandedTags = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.opacity = isLoading ? 0.5 : 1
        tagClipLayer.opacity = isLoading ? 0.5 : 1
        if isLoading {
            let indicator = spinner ?? {
                let s = NSProgressIndicator()
                s.style = .spinning
                s.controlSize = .small
                addSubview(s)
                spinner = s
                return s
            }()
            indicator.isHidden = false
            indicator.startAnimation(nil)
        } else if let indicator = spinner {
            indicator.stopAnimation(nil)
            indicator.removeFromSuperview()
            spinner = nil
        }

        cachedShowsCaption = entry.kind == .screen && showsCaption(entry)
        switch entry.kind {
        case .text:
            cancelImage()
            imageClipLayer.isHidden = true
        case .screen:
            imageClipLayer.isHidden = false
            dividerLayer.isHidden = false
            loadImage(for: entry, fetch: fetchImage)
        }

        configureTags(entry.tags, picked: tag)
        applyPin()
        CATransaction.commit()
        textDirty = true
        tagsDirty = true
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        if let entry {
            configureTags(entry.tags, picked: pickedTag)
        }
        textDirty = true
        tagsDirty = true
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let nextScale = window?.backingScaleFactor ?? 2
        if nextScale != backingScale {
            backingScale = nextScale
            textLayer.contentsScale = backingScale
            tagLayer.contentsScale = backingScale
            pinLayer.contentsScale = backingScale
            selectionBadgeLayer.contentsScale = backingScale
        }
        applyAppearance()
    }

    override func layout() {
        super.layout()
        guard let entry else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let width = bounds.width
        let height = bounds.height
        bodyLayer.frame = bounds
        pressFillLayer.frame = bounds
        pressRimLayer.frame = bounds
        selectionRing.frame = bounds

        let tagY = height - Self.bottomInset - Self.tagBarHeight
        let spinnerSize: CGFloat = 16
        let tagWidth = max(0, width - inset * 2 - (isLoading ? spinnerSize + Self.tagSpacing : 0))
        tagClipLayer.frame = NSRect(x: inset, y: tagY, width: tagWidth, height: Self.tagBarHeight)
        pinLayer.frame = NSRect(
            x: width - Self.pinReach - Self.badgeSide / 2, y: Self.pinReach - Self.badgeSide / 2,
            width: Self.badgeSide, height: Self.badgeSide
        )
        selectionBadgeLayer.frame = NSRect(
            x: Self.pinReach - Self.badgeSide / 2, y: Self.pinReach - Self.badgeSide / 2,
            width: Self.badgeSide, height: Self.badgeSide
        )
        if isLoading, let spinner {
            spinner.frame = NSRect(
                x: width - inset - spinnerSize,
                y: tagY + (Self.tagBarHeight - spinnerSize) / 2,
                width: spinnerSize, height: spinnerSize
            )
        }
        layoutTags(clipWidth: tagWidth)

        let contentHeight = max(0, tagY)
        contentLayer.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)

        let textWidth = max(0, width - inset * 2)
        let sizeChanged = abs(textWidth - lastTextWidth) > 0.5 || abs(contentHeight - lastTextHeight) > 0.5
        if textDirty || sizeChanged {
            lastTextWidth = textWidth
            lastTextHeight = contentHeight
            textDirty = false
            layoutTextAndImage(entry: entry, width: width, contentHeight: contentHeight, textWidth: textWidth)
        } else if entry.kind == .screen {
            layoutImageLayers()
        }
    }

    private func layoutTextAndImage(entry: LibraryEntry, width: CGFloat, contentHeight: CGFloat, textWidth: CGFloat) {
        let key = CardTextLayoutCache.Key(
            id: entry.id,
            title: entry.title,
            excerpt: entry.kind == .text || cachedShowsCaption ? entry.excerpt : "",
            query: entry.kind == .text || cachedShowsCaption ? query : "",
            isScreen: entry.kind == .screen,
            isTall: entry.isTall,
            showsCaption: cachedShowsCaption,
            textWidth: Int((textWidth * 2).rounded()),
            contentHeight: Int((contentHeight * 2).rounded()),
            isDark: isDark,
            inset: Int(inset)
        )
        let layout: CardTextLayoutCache.Entry
        if let cached = CardTextLayoutCache.get(key) {
            layout = cached
        } else {
            let colors = CardColors.forMode(isDark: isDark)
            let titleAttr = NSAttributedString(
                string: entry.title,
                attributes: [
                    .font: Self.titleFont,
                    .kern: -0.14,
                    .foregroundColor: colors.inkNS,
                ]
            )
            let excerptAttr: NSAttributedString? = (entry.kind == .text || cachedShowsCaption)
                ? Self.excerptString(entry.excerpt, query: query, colors: colors)
                : nil
            switch entry.kind {
            case .text:
                let areaHeight = max(0, contentHeight - inset - 8)
                var drawn: [CardTextLayer.DrawnLine] = []
                let titleLines = Self.makeLines(
                    from: titleAttr, width: textWidth, maxLines: 2,
                    lineHeight: Self.titleLineHeight, lineSpacing: 1,
                    ascent: ceil(Self.titleFont.ascender), startY: 0
                )
                drawn.append(contentsOf: titleLines.lines)

                let excerptStartY = titleLines.height + 10
                let remaining = max(0, areaHeight - excerptStartY)
                let usedHeight: CGFloat
                if remaining > 0, let excerptAttr {
                    let maxLines = max(1, Int((remaining + 4) / Self.excerptLineHeight))
                    let excerptLines = Self.makeLines(
                        from: excerptAttr, width: textWidth, maxLines: maxLines,
                        lineHeight: Self.excerptRawLineHeight, lineSpacing: 4,
                        ascent: ceil(Self.excerptFont.ascender), startY: excerptStartY
                    )
                    drawn.append(contentsOf: excerptLines.lines)
                    usedHeight = min(areaHeight, excerptLines.height > 0 ? excerptStartY + excerptLines.height + 2 : titleLines.height + 2)
                } else {
                    usedHeight = min(areaHeight, titleLines.height + 2)
                }
                layout = CardTextLayoutCache.Entry(
                    lines: drawn, textY: inset, textHeight: usedHeight, imageHeight: 0
                )

            case .screen:
                let titleLines = Self.makeLines(
                    from: titleAttr, width: textWidth, maxLines: 1,
                    lineHeight: Self.titleLineHeight, lineSpacing: 1,
                    ascent: ceil(Self.titleFont.ascender), startY: 0
                )
                let titleHeight = max(titleLines.height, Self.titleLineHeight)
                let captionMaxLines = entry.isTall ? 4 : 2
                let captionHeight = cachedShowsCaption ? Self.excerptLineHeight * CGFloat(captionMaxLines) + 4 : 0
                let textBottom = contentHeight - 4
                let titleY = textBottom - captionHeight - titleHeight
                let imageHeight = max(0, titleY - 12)

                var drawn = titleLines.lines
                if cachedShowsCaption, let excerptAttr {
                    let excerptLines = Self.makeLines(
                        from: excerptAttr, width: textWidth, maxLines: captionMaxLines,
                        lineHeight: Self.excerptRawLineHeight, lineSpacing: 4,
                        ascent: ceil(Self.excerptFont.ascender), startY: titleHeight + 4
                    )
                    drawn.append(contentsOf: excerptLines.lines)
                }
                let textHeight = max(0, textBottom - titleY)
                layout = CardTextLayoutCache.Entry(
                    lines: drawn, textY: titleY, textHeight: textHeight, imageHeight: imageHeight
                )
            }
            CardTextLayoutCache.set(layout, for: key)
        }

        if entry.kind == .screen {
            imageClipLayer.frame = NSRect(x: 0, y: 0, width: width, height: layout.imageHeight)
        }
        textLayer.frame = NSRect(x: inset, y: layout.textY, width: textWidth, height: layout.textHeight)
        textLayer.contentsScale = backingScale
        textLayer.update(lines: layout.lines, height: layout.textHeight)
        if entry.kind == .screen {
            layoutImageLayers()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        let modified = Self.isCardModifier(NSEvent.modifierFlags)
        if !modified, !pinLayer.isHidden, pinCovers(local) {
            return self
        }
        return bounds.contains(local) ? self : nil
    }

    private func pinCovers(_ localPoint: NSPoint) -> Bool {
        hypot(localPoint.x - pinLayer.frame.midX, localPoint.y - pinLayer.frame.midY) <= Self.badgeCircle / 2 + 3
    }

    private func tagHit(at localPoint: NSPoint) -> String? {
        guard tagClipLayer.frame.contains(localPoint) else { return nil }
        let x = localPoint.x - tagClipLayer.frame.minX + tagScrollOffset
        for slot in tagSlots {
            if x >= slot.frame.minX && x <= slot.frame.maxX {
                return slot.name
            }
        }
        return nil
    }

    func canScrollTags(at windowPoint: NSPoint, forward: Bool) -> Bool {
        let local = convert(windowPoint, from: nil)
        guard tagClipLayer.frame.contains(local) else { return false }
        let maxOffset = tagContentWidth - tagClipLayer.bounds.width
        guard maxOffset > 0.5 else { return false }
        return forward ? tagScrollOffset < maxOffset - 0.5 : tagScrollOffset > 0.5
    }

    private static func isCardModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.shift) || flags.contains(.command)
    }

    private func pressIntent(for flags: NSEvent.ModifierFlags) -> PressIntent {
        if flags.contains(.shift) {
            return .select
        }
        if flags.contains(.command), !hasSelection, onOpenBeside != nil {
            return .openBeside
        }
        return .open
    }

    func hover(at localPoint: NSPoint?) {
        if let localPoint {
            let overPin = !pinLayer.isHidden && pinCovers(localPoint)
            let inside = overPin || bounds.contains(localPoint)
            setHovered(inside)
            setPinPointed(overPin)
        } else {
            setHovered(false)
            setPinPointed(false)
        }
    }

    private func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        showFace()
        applyPin()
    }

    private func setPinPointed(_ pointed: Bool) {
        guard pointed != isPinPointed else { return }
        isPinPointed = pointed
        toolTip = pointed ? (entry?.isPinned == true ? "Unpin" : "Pin") : nil
        updatePinContents()
    }

    private func showFace(animated: Bool = true) {
        let tint: Float = isPressedIn ? 1 : isHovered ? 0.45 : 0
        let edge: Float = (isPressedIn || isHovered) ? 1 : 0
        guard pressFillLayer.opacity != tint || pressRimLayer.opacity != edge else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(isPressedIn ? 0.06 : isHovered ? 0.12 : 0.2)
        pressFillLayer.opacity = tint
        pressRimLayer.opacity = edge
        CATransaction.commit()
    }

    override func scrollWheel(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let maxOffset = tagContentWidth - tagClipLayer.bounds.width
        if maxOffset > 0.5, tagClipLayer.frame.contains(local) {
            let isStart = event.phase == .began || event.phase == .mayBegin || (event.phase.isEmpty && event.momentumPhase.isEmpty)
            if isStart {
                isScrollingTags = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            }
            if isScrollingTags {
                if !hasExpandedTags {
                    hasExpandedTags = true
                    tagsDirty = true
                    layoutTags(clipWidth: tagClipLayer.bounds.width)
                }
                let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 12
                tagScrollOffset = min(max(0, tagScrollOffset - delta), maxOffset)
                updateTagScrollPosition()
                if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                    isScrollingTags = false
                }
                return
            }
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLoading else { return }
        let local = convert(event.locationInWindow, from: nil)
        let intent = pressIntent(for: event.modifierFlags)
        if intent == .open, !pinLayer.isHidden, pinCovers(local) {
            isPressingPin = true
            isPinHighlighted = true
            updatePinContents()
            return
        }
        if intent == .open, !hasSelection, let tag = tagHit(at: local) {
            pressedTagName = tag
            return
        }
        isPressing = true
        isPressedIn = true
        pressIntent = intent
        pressPoint = event.locationInWindow
        showFace()
    }

    override func mouseDragged(with event: NSEvent) {
        if isPressingPin {
            let local = convert(event.locationInWindow, from: nil)
            let inside = pinCovers(local)
            if inside != isPinHighlighted {
                isPinHighlighted = inside
                updatePinContents()
            }
            return
        }
        if pressedTagName != nil {
            return
        }
        guard isPressing else { return }
        let point = event.locationInWindow
        if isDragging {
            onDrag?(.moved(point))
            return
        }
        if pressIntent == .open, let onDrag, hypot(point.x - pressPoint.x, point.y - pressPoint.y) > Self.dragSlack {
            isDragging = true
            isPressedIn = false
            showFace()
            onDrag(.began(pressPoint))
            onDrag(.moved(point))
            return
        }
        isPressedIn = bounds.contains(convert(point, from: nil))
        showFace()
    }

    func setLifted(_ isLifted: Bool) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = isLifted ? 0.3 : 0
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: layer.contentsAreFlipped() ? 8 : -8)
        layer.shadowPath = isLifted
            ? CGPath(roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
            : nil
        CATransaction.commit()
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if isPressingPin {
            isPressingPin = false
            isPinHighlighted = false
            updatePinContents()
            if !isLoading, pinCovers(local) {
                onPin()
            }
            return
        }
        if let tag = pressedTagName {
            pressedTagName = nil
            if !isLoading, tagHit(at: local) == tag {
                onPick(tag)
            }
            return
        }
        let downIntent = pressIntent
        let upIntent = pressIntent(for: event.modifierFlags)
        pressIntent = .open
        isPressedIn = false
        showFace()
        if isDragging {
            isDragging = false
            isPressing = false
            onDrag?(.ended)
            return
        }
        guard isPressing, !isLoading else {
            isPressing = false
            return
        }
        isPressing = false
        if bounds.contains(local) {
            if downIntent == .select || upIntent == .select || hasSelection {
                onSelect()
            } else if (downIntent == .openBeside || upIntent == .openBeside), let onOpenBeside {
                onOpenBeside()
            } else {
                onOpen()
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isLoading else { return nil }
        let state = menuState()
        let menu = NSMenu()
        if !state.isBatch, onOpenBeside != nil {
            let besideItem = NSMenuItem(title: "Open to the Side", action: #selector(openBeside), keyEquivalent: "")
            besideItem.target = self
            besideItem.image = NSImage(systemSymbolName: "rectangle.righthalf.inset.filled", accessibilityDescription: nil)
            menu.addItem(besideItem)
        }
        if canSelect {
            let selectItem = NSMenuItem(title: isSelected ? "Deselect" : "Select", action: #selector(toggleSelection), keyEquivalent: "")
            selectItem.target = self
            selectItem.image = NSImage(
                systemSymbolName: isSelected ? "checkmark.circle.fill" : "checkmark.circle", accessibilityDescription: nil
            )
            menu.addItem(selectItem)
        }
        if menu.numberOfItems > 0 {
            menu.addItem(.separator())
        }
        if !state.tags.isEmpty {
            let tagItem = NSMenuItem(title: "Tag", action: nil, keyEquivalent: "")
            tagItem.image = NSImage(systemSymbolName: "number", accessibilityDescription: nil)
            let submenu = NSMenu()
            for tag in state.tags {
                let item = NSMenuItem(title: "#\(tag.name)", action: #selector(toggleMenuTag(_:)), keyEquivalent: "")
                item.target = self
                item.state = tag.state
                item.representedObject = tag.name
                submenu.addItem(item)
            }
            tagItem.submenu = submenu
            menu.addItem(tagItem)
        }
        if !state.isBatch {
            if entry?.kind == .screen, entry?.picture != nil {
                let copyImageItem = NSMenuItem(title: "Copy Image", action: #selector(copyImage), keyEquivalent: "")
                copyImageItem.target = self
                copyImageItem.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
                menu.addItem(copyImageItem)
            }

            let copyTextItem = NSMenuItem(title: "Copy Text", action: #selector(copyText), keyEquivalent: "")
            copyTextItem.target = self
            copyTextItem.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: nil)
            menu.addItem(copyTextItem)

            if entry?.link != nil {
                let copyLinkItem = NSMenuItem(title: "Copy Link", action: #selector(copyLink), keyEquivalent: "")
                copyLinkItem.target = self
                copyLinkItem.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
                menu.addItem(copyLinkItem)
            }

            let isPinned = entry?.isPinned == true
            let pinItem = NSMenuItem(title: isPinned ? "Unpin" : "Pin", action: #selector(togglePin), keyEquivalent: "")
            pinItem.target = self
            pinItem.image = NSImage(systemSymbolName: isPinned ? "pin.slash" : "pin", accessibilityDescription: nil)
            menu.addItem(pinItem)
        }
        if let removeTag = state.removeTag {
            let removeItem = NSMenuItem(title: "Remove #\(removeTag)", action: #selector(removeActiveTag(_:)), keyEquivalent: "")
            removeItem.target = self
            removeItem.representedObject = removeTag
            removeItem.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            menu.addItem(removeItem)
        }
        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        let deleteItem = NSMenuItem(title: state.deleteTitle, action: #selector(deleteCard), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        menu.addItem(deleteItem)
        return menu
    }

    @objc private func removeActiveTag(_ sender: NSMenuItem) {
        guard !isLoading, let tag = sender.representedObject as? String else { return }
        onToggleTag(tag, false)
    }

    @objc private func toggleMenuTag(_ sender: NSMenuItem) {
        guard !isLoading, let tag = sender.representedObject as? String else { return }
        onToggleTag(tag, sender.state != .on)
    }

    @objc private func toggleSelection() {
        guard !isLoading else { return }
        onSelect()
    }

    @objc private func openBeside() {
        guard !isLoading else { return }
        onOpenBeside?()
    }

    @objc private func copyText() {
        guard !isLoading else { return }
        onCopyText()
    }

    @objc private func copyImage() {
        guard !isLoading else { return }
        onCopyImage()
    }

    @objc private func copyLink() {
        guard !isLoading else { return }
        onCopyLink()
    }

    @objc private func deleteCard() {
        onDelete()
    }

    @objc private func togglePin() {
        guard !isLoading else { return }
        onPin()
    }

    private func applySelection() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionRing.isHidden = !isSelected
        selectionBadgeLayer.isHidden = !isSelected
        if isSelected {
            selectionBadgeLayer.contentsScale = backingScale
            selectionBadgeLayer.contents = BadgeImages.selection(isDark: isDark, scale: backingScale)
        }
        CATransaction.commit()
    }

    private func applyPin() {
        let isPinned = entry?.isPinned == true
        let hidden = !showsPin || isLoading || hasSelection || !(isPinned || isHovered)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pinLayer.isHidden = hidden
        if !hidden {
            updatePinContents()
        }
        CATransaction.commit()
    }

    private func updatePinContents() {
        guard !pinLayer.isHidden else { return }
        let isPinned = entry?.isPinned == true
        pinLayer.contentsScale = backingScale
        pinLayer.contents = BadgeImages.pin(
            isDark: isDark, isPinned: isPinned, isPointed: isPinPointed, isHighlighted: isPinHighlighted, scale: backingScale
        )
    }

    private func showsCaption(_ entry: LibraryEntry) -> Bool {
        entry.isSnippet && entry.excerpt.split { !$0.isLetter }.filter { $0.count >= 2 }.count >= 4
    }

    private func applyAppearance() {
        isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let colors = CardColors.forMode(isDark: isDark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bodyLayer.backgroundColor = colors.card
        bodyLayer.borderColor = colors.line
        imageClipLayer.backgroundColor = colors.chip
        dimLayer.backgroundColor = colors.dim
        dividerLayer.backgroundColor = colors.line
        pressFillLayer.backgroundColor = colors.chip
        pressRimLayer.borderColor = colors.rim
        selectionRing.borderColor = colors.ink
        leadingFadeLayer.colors = [colors.card, colors.cardClear]
        trailingFadeLayer.colors = [colors.cardClear, colors.card]
        if !selectionBadgeLayer.isHidden {
            selectionBadgeLayer.contents = BadgeImages.selection(isDark: isDark, scale: backingScale)
        }
        if !pinLayer.isHidden {
            updatePinContents()
        }
        CATransaction.commit()
    }

    private func configureTags(_ tags: [String], picked: String?) {
        let topics = Set(entry?.topics ?? [])
        let hasLeadingOrigin = tags.first.map { !topics.contains($0) } ?? false
        let ordered = picked.map(topics.contains) == true
            ? TagNames.ordered(tags, picked: picked, keepingLeading: hasLeadingOrigin)
            : tags
        iconTask?.cancel()
        iconTask = nil
        if hasLeadingOrigin, let appID = entry?.appID {
            if let cached = AppIcons.cachedCGIcon(for: appID) {
                originIconImage = cached
            } else {
                originIconImage = nil
                let expectedID = entry?.id
                iconTask = Task { [weak self] in
                    let loaded = await AppIcons.loadCGIcon(for: appID)
                    guard !Task.isCancelled, let self, let loaded, self.entry?.id == expectedID else { return }
                    self.originIconImage = loaded
                    if let current = self.entry {
                        self.configureTags(current.tags, picked: self.pickedTag)
                        self.tagsDirty = true
                        self.needsLayout = true
                    }
                }
            }
        } else {
            originIconImage = nil
        }

        var slots: [TagSlot] = []
        slots.reserveCapacity(ordered.count)
        var x: CGFloat = originIconImage != nil ? 19 : 0
        let height = Self.tagBarHeight
        for tag in ordered {
            let isChip = topics.contains(tag)
            let cached = TagLineCache.item(tag: tag, isChip: isChip, isDark: isDark)
            let size = isChip
                ? NSSize(width: ceil(cached.width) + Self.chipPadding * 2, height: Self.chipHeight)
                : NSSize(width: ceil(cached.width) + 2, height: Self.chipHeight)
            let rect = CGRect(x: x, y: (height - size.height) / 2, width: size.width, height: size.height)
            slots.append(TagSlot(name: tag, isChip: isChip, frame: rect, cached: cached))
            x += size.width + (isChip ? Self.chipSpacing : Self.tagSpacing)
        }
        let used = slots.isEmpty ? x : x - (slots[slots.count - 1].isChip ? Self.chipSpacing : Self.tagSpacing)
        tagSlots = slots
        tagContentWidth = ceil(used)
    }

    private func layoutTags(clipWidth: CGFloat) {
        let layerWidth = hasExpandedTags ? max(tagContentWidth, clipWidth) : min(max(tagContentWidth, 0), clipWidth)
        if abs(clipWidth - lastTagClipWidth) > 0.5 {
            lastTagClipWidth = clipWidth
            tagsDirty = true
        }
        let maxOffset = max(0, tagContentWidth - clipWidth)
        if tagScrollOffset > maxOffset {
            tagScrollOffset = maxOffset
        }
        tagLayer.frame = NSRect(x: -tagScrollOffset, y: 0, width: layerWidth, height: Self.tagBarHeight)
        leadingFadeLayer.frame = NSRect(x: 0, y: 0, width: Self.tagFadeWidth, height: Self.tagBarHeight)
        trailingFadeLayer.frame = NSRect(x: max(0, clipWidth - Self.tagFadeWidth), y: 0, width: Self.tagFadeWidth, height: Self.tagBarHeight)
        updateTagFadeVisibility(clipWidth: clipWidth)

        if tagsDirty {
            tagsDirty = false
            let colors = CardColors.forMode(isDark: isDark)
            let drawItems = tagSlots.compactMap { slot -> CardTagLayer.Item? in
                if !hasExpandedTags, slot.frame.minX > clipWidth { return nil }
                return CardTagLayer.Item(
                    frame: slot.frame,
                    isChip: slot.isChip,
                    line: slot.cached.line,
                    ascent: slot.cached.ascent,
                    descent: slot.cached.descent
                )
            }
            tagLayer.contentsScale = backingScale
            tagLayer.update(
                icon: originIconImage,
                items: drawItems,
                chipColor: colors.chip,
                height: Self.tagBarHeight,
                chipPadding: Self.chipPadding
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
        let canScroll = tagContentWidth > clipWidth + 0.5
        leadingFadeLayer.isHidden = !(canScroll && tagScrollOffset > 0.5)
        trailingFadeLayer.isHidden = !(canScroll && tagScrollOffset + clipWidth < tagContentWidth - 0.5)
    }

    private func loadImage(for entry: LibraryEntry, fetch: @escaping @Sendable (FileID, Int) async -> CGImage?) {
        guard let file = entry.picture?.file else {
            cancelImage()
            return
        }
        let maxSide = entry.isTall ? 900 : 600
        let key = "\(file.rawValue)-\(maxSide)"
        if loadedKey == key, loadedImage != nil {
            return
        }
        imageTask?.cancel()
        imageTask = nil
        loadedKey = key
        if let cached = ImageCache.image(for: file, maxSide: maxSide) {
            setImage(cached)
            return
        }
        setImage(nil)
        imageTask = Task { [weak self] in
            let made = await ImageCache.load(file: file, maxSide: maxSide, fetch: fetch)
            guard !Task.isCancelled, let self, self.loadedKey == key else { return }
            self.setImage(made)
        }
    }

    private func cancelImage() {
        imageTask?.cancel()
        imageTask = nil
        loadedKey = nil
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
        dividerLayer.frame = NSRect(x: 0, y: 0, width: host.width, height: 1)
        guard let image = loadedImage, host.width > 0, host.height > 0, image.width > 0, image.height > 0 else {
            imageLayer.frame = .zero
            return
        }
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let scale = max(host.width / imageWidth, host.height / imageHeight)
        let drawWidth = imageWidth * scale
        let drawHeight = imageHeight * scale
        imageLayer.frame = NSRect(x: 0, y: host.height - drawHeight, width: drawWidth, height: drawHeight)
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
                line = CTLineCreateTruncatedLine(remaining, Double(width), .end, token) ?? CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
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

    private static func excerptString(_ text: String, query: String, colors: CardColors) -> NSAttributedString {
        let words = query.split(whereSeparator: \.isWhitespace).filter { $0.count > 1 }
        if words.isEmpty {
            return NSAttributedString(
                string: text,
                attributes: [.font: excerptFont, .foregroundColor: colors.grayNS]
            )
        }
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [.font: excerptFont, .foregroundColor: colors.grayNS]
        )
        let source = text as NSString
        let full = NSRange(location: 0, length: source.length)
        for word in words {
            let term = String(word)
            var search = full
            while search.length > 0 {
                let found = source.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: search)
                if found.location == NSNotFound { break }
                attributed.addAttribute(.foregroundColor, value: colors.inkNS, range: found)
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
    let rim: CGColor
    let ink: CGColor
    let inkNS: NSColor
    let grayNS: NSColor
    let bodyNS: NSColor

    private static let light = make(isDark: false)
    private static let dark = make(isDark: true)

    static func forMode(isDark: Bool) -> CardColors {
        isDark ? dark : light
    }

    private static func make(isDark: Bool) -> CardColors {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        var result: CardColors?
        appearance.performAsCurrentDrawingAppearance {
            let cardNS = Palette.cardColor.usingColorSpace(.sRGB) ?? Palette.cardColor
            result = CardColors(
                card: cardNS.cgColor,
                cardClear: cardNS.withAlphaComponent(0).cgColor,
                line: Palette.lineColor.cgColor,
                chip: Palette.chipColor.cgColor,
                dim: Palette.dimColor.cgColor,
                rim: Palette.rimColor.cgColor,
                ink: Palette.inkColor.cgColor,
                inkNS: Palette.inkColor.usingColorSpace(.sRGB) ?? Palette.inkColor,
                grayNS: Palette.grayColor.usingColorSpace(.sRGB) ?? Palette.grayColor,
                bodyNS: Palette.bodyColor.usingColorSpace(.sRGB) ?? Palette.bodyColor
            )
        }
        return result!
    }
}

@MainActor
private enum CardTextLayoutCache {
    struct Key: Hashable {
        let id: Item.ID
        let title: String
        let excerpt: String
        let query: String
        let isScreen: Bool
        let isTall: Bool
        let showsCaption: Bool
        let textWidth: Int
        let contentHeight: Int
        let isDark: Bool
        let inset: Int
    }

    struct Entry {
        let lines: [CardTextLayer.DrawnLine]
        let textY: CGFloat
        let textHeight: CGFloat
        let imageHeight: CGFloat
    }

    private static let limit = 200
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
        if cache.count > 48 {
            cache.removeAll(keepingCapacity: false)
        }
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
        let isDark: Bool
    }

    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static var cache: [Key: Item] = [:]

    static func trim() {
        if cache.count > 128 {
            cache.removeAll(keepingCapacity: false)
        }
    }

    static func item(tag: String, isChip: Bool, isDark: Bool) -> Item {
        let key = Key(tag: tag, isChip: isChip, isDark: isDark)
        if let existing = cache[key] {
            return existing
        }
        if cache.count > 512 {
            cache.removeAll(keepingCapacity: true)
        }
        let colors = CardColors.forMode(isDark: isDark)
        let attr = NSAttributedString(
            string: isChip ? "#\(tag)" : tag,
            attributes: [.font: font, .foregroundColor: isChip ? colors.bodyNS : colors.grayNS]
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
    private struct PinKey: Hashable {
        let isDark: Bool
        let isPinned: Bool
        let isPointed: Bool
        let isHighlighted: Bool
        let scale: Int
    }

    private struct SelectionKey: Hashable {
        let isDark: Bool
        let scale: Int
    }

    private static var pins: [PinKey: CGImage] = [:]
    private static var selections: [SelectionKey: CGImage] = [:]

    static func pin(isDark: Bool, isPinned: Bool, isPointed: Bool, isHighlighted: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = PinKey(isDark: isDark, isPinned: isPinned, isPointed: isPointed, isHighlighted: isHighlighted, scale: s)
        if let cached = pins[key] { return cached }
        let image = render(side: 34, scale: CGFloat(s), isDark: isDark) { context, bounds in
            let badge: CGFloat = 22
            let circle = NSRect(x: bounds.midX - badge / 2, y: bounds.midY - badge / 2, width: badge, height: badge)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.22).cgColor)
            Palette.badgeColor.setFill()
            NSBezierPath(ovalIn: circle).fill()
            context.restoreGState()

            Palette.rimColor.setStroke()
            NSBezierPath(ovalIn: circle.insetBy(dx: 0.5, dy: 0.5)).stroke()

            let ink = isPinned || isPointed || isHighlighted ? Palette.inkColor : Palette.grayColor
            let look = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
            guard let glyph = NSImage(systemSymbolName: isPinned ? "pin.fill" : "pin", accessibilityDescription: nil)?
                .withSymbolConfiguration(look)
            else { return }
            context.saveGState()
            context.translateBy(x: circle.midX, y: circle.midY)
            context.rotate(by: -.pi / 4)
            glyph.draw(
                in: NSRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height),
                from: .zero, operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1, respectFlipped: false, hints: nil
            )
            context.restoreGState()
        }
        if let image { pins[key] = image }
        return image
    }

    static func selection(isDark: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = SelectionKey(isDark: isDark, scale: s)
        if let cached = selections[key] { return cached }
        let image = render(side: 34, scale: CGFloat(s), isDark: isDark) { context, bounds in
            let badge: CGFloat = 22
            let circle = NSRect(x: bounds.midX - badge / 2, y: bounds.midY - badge / 2, width: badge, height: badge)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.24).cgColor)
            Palette.inkColor.setFill()
            NSBezierPath(ovalIn: circle).fill()
            context.restoreGState()

            Palette.pageColor.setStroke()
            let border = NSBezierPath(ovalIn: circle.insetBy(dx: 0.75, dy: 0.75))
            border.lineWidth = 1.5
            border.stroke()

            let look = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [Palette.pageColor]))
            guard let glyph = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(look)
            else { return }
            glyph.draw(
                in: NSRect(
                    x: circle.midX - glyph.size.width / 2, y: circle.midY - glyph.size.height / 2,
                    width: glyph.size.width, height: glyph.size.height
                ),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil
            )
        }
        if let image { selections[key] = image }
        return image
    }

    private static func render(
        side: CGFloat, scale: CGFloat, isDark: Bool, draw: (CGContext, NSRect) -> Void
    ) -> CGImage? {
        let px = Int((side * scale).rounded())
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            draw(ctx, NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.restoreGraphicsState()
        }
        return ctx.makeImage()
    }
}

private final class CardTextLayer: CALayer {
    struct DrawnLine: @unchecked Sendable {
        let line: CTLine
        let x: CGFloat
        let baselineFromTop: CGFloat
    }

    private struct State: @unchecked Sendable {
        var lines: [DrawnLine] = []
        var height: CGFloat = 0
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

    func update(lines: [DrawnLine], height: CGFloat) {
        state.withLock {
            $0.lines = lines
            $0.height = height
        }
        setNeedsDisplay()
    }

    func clearBacking() {
        contents = nil
    }

    override func draw(in ctx: CGContext) {
        let snapshot = state.withLock { $0 }
        guard !snapshot.lines.isEmpty else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(false)
        ctx.textMatrix = .identity
        let height = snapshot.height
        for item in snapshot.lines {
            ctx.textPosition = CGPoint(x: item.x, y: height - item.baselineFromTop)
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
        var icon: CGImage?
        var items: [Item] = []
        var chipColor: CGColor?
        var height: CGFloat = 24
        var chipPadding: CGFloat = 7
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

    func update(icon: CGImage?, items: [Item], chipColor: CGColor, height: CGFloat, chipPadding: CGFloat) {
        state.withLock {
            $0.icon = icon
            $0.items = items
            $0.chipColor = chipColor
            $0.height = height
            $0.chipPadding = chipPadding
        }
        setNeedsDisplay()
    }

    func clearBacking() {
        contents = nil
    }

    override func draw(in ctx: CGContext) {
        let snapshot = state.withLock { $0 }
        let height = snapshot.height
        if let icon = snapshot.icon {
            let side: CGFloat = 14
            ctx.draw(icon, in: CGRect(x: 0, y: (height - side) / 2, width: side, height: side))
        }
        guard !snapshot.items.isEmpty else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(false)
        ctx.textMatrix = .identity
        for item in snapshot.items {
            let rect = CGRect(
                x: item.frame.minX,
                y: height - item.frame.maxY,
                width: item.frame.width,
                height: item.frame.height
            )
            if item.isChip, let chipColor = snapshot.chipColor {
                let path = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
                ctx.setFillColor(chipColor)
                ctx.addPath(path)
                ctx.fillPath()
            }
            let textX = item.isChip ? rect.minX + snapshot.chipPadding : rect.minX + 1
            let baselineY = rect.midY - (item.ascent - item.descent) / 2
            ctx.textPosition = CGPoint(x: textX, y: baselineY)
            CTLineDraw(item.line, ctx)
        }
    }
}
