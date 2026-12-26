#if os(macOS)
import AppKit
import CoreText
import QuartzCore
import RiverDesign
import RiverImages

@MainActor
public final class GridCardView: NSView {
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
            for entry: GridCard,
            selected: Set<GridCard.ID> = [],
            byID: [GridCard.ID: GridCard] = [:],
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

    struct Actions {
        var open: () -> Void = {}
        var openBeside: (() -> Void)?
        var select: () -> Void = {}
        var pick: (String) -> Void = { _ in }
        var pin: () -> Void = {}
        var drag: ((Drag) -> Void)?
        var delete: () -> Void = {}
        var toggleTag: (String, Bool) -> Void = { _, _ in }
        var newTag: ((NSView) -> Void)?
        var copyText: () -> Void = {}
        var copyImage: () -> Void = {}
        var copyLink: () -> Void = {}
        var menuState: () -> MenuState = { MenuState(isBatch: false, deleteTitle: "Delete", removeTag: nil, tags: []) }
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
    private static let formatInset: CGFloat = 10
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

    public override class var isCompatibleWithResponsiveScrolling: Bool { true }
    public override var isFlipped: Bool { true }

    private let bodyLayer = CALayer()
    private let contentLayer = CALayer()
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
    private let pressFillLayer = CALayer()
    private let pressRimLayer = CALayer()
    private let selectionRing = CALayer()
    private let pinLayer = CALayer()
    private let selectionBadgeLayer = CALayer()
    private var spinner: NSProgressIndicator?

    private var entry: GridCard?
    private var pictures: GridPictures?
    private var query = ""
    private var pickedTag: String?
    private var isLoading = false
    private var isSelected = false
    private var hasSelection = false
    private var actions = Actions()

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
    var inset = GridCardView.horizontalInset {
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

    public override init(frame frameRect: NSRect) {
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
        formatLayer.actions = Self.noActions
        imageClipLayer.addSublayer(formatLayer)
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
    public required init?(coder: NSCoder) {
        nil
    }

    public override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    public override var fittingSize: NSSize { bounds.size }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    public override func prepareForReuse() {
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
        if entry.hasPreview, loadedImage == nil, let pictures {
            loadImage(for: entry, fetch: pictures.fetchImage)
        }
        if textLayer.contents == nil, !textLayer.isHidden, !textLayer.frame.isEmpty {
            textLayer.setNeedsDisplay()
        }
        if tagLayer.contents == nil, !tagClipLayer.isHidden, !tagLayer.frame.isEmpty {
            tagLayer.setNeedsDisplay()
        }
    }

    func configure(
        entry: GridCard, pictures: GridPictures, query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool, canSelect: Bool, actions: Actions
    ) {
        self.pictures = pictures
        self.actions = actions

        let selectionChanged = isSelected != self.isSelected || hasSelection != self.hasSelection
        self.isSelected = isSelected
        self.hasSelection = hasSelection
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

        cachedShowsCaption = entry.hasPreview && showsCaption(entry)
        if !entry.hasPreview {
            cancelImage()
            imageClipLayer.isHidden = true
        } else {
            imageClipLayer.isHidden = false
            dividerLayer.isHidden = false
            loadImage(for: entry, fetch: pictures.fetchImage)
        }

        configureTags(entry.tags, picked: tag)
        applyPin()
        CATransaction.commit()
        textDirty = true
        tagsDirty = true
        needsLayout = true
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        if let entry {
            configureTags(entry.tags, picked: pickedTag)
        }
        textDirty = true
        tagsDirty = true
        needsLayout = true
    }

    public override func viewDidMoveToWindow() {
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

    public override func layout() {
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
        let sizeChanged = abs(textWidth - lastTextWidth) >= 0.5 || abs(contentHeight - lastTextHeight) >= 0.5
        if textDirty || sizeChanged {
            lastTextWidth = textWidth
            lastTextHeight = contentHeight
            textDirty = false
            layoutTextAndImage(entry: entry, width: width, contentHeight: contentHeight, textWidth: textWidth)
        } else if entry.hasPreview {
            layoutImageLayers()
        }
    }

    private func layoutTextAndImage(entry: GridCard, width: CGFloat, contentHeight: CGFloat, textWidth: CGFloat) {
        let key = CardTextLayoutCache.Key(
            id: entry.id,
            title: entry.title,
            excerpt: !entry.hasPreview || cachedShowsCaption ? entry.excerpt : "",
            query: !entry.hasPreview || cachedShowsCaption ? query : "",
            hasPreview: entry.hasPreview,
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
            let excerptAttr: NSAttributedString? = (!entry.hasPreview || cachedShowsCaption)
                ? Self.excerptString(entry.excerpt, query: query, colors: colors)
                : nil
            if !entry.hasPreview {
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

            } else {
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

        if entry.hasPreview {
            imageClipLayer.frame = NSRect(x: 0, y: 0, width: width, height: layout.imageHeight)
        }
        textLayer.frame = NSRect(x: inset, y: layout.textY, width: textWidth, height: layout.textHeight)
        textLayer.contentsScale = backingScale
        textLayer.update(lines: layout.lines, height: layout.textHeight)
        if entry.hasPreview {
            layoutImageLayers()
        }
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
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

    public func canScrollTags(at windowPoint: NSPoint, forward: Bool) -> Bool {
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
        if flags.contains(.command), !hasSelection, actions.openBeside != nil {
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

    public override func scrollWheel(with event: NSEvent) {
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

    public override func mouseDown(with event: NSEvent) {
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

    public override func mouseDragged(with event: NSEvent) {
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
            actions.drag?(.moved(point))
            return
        }
        if pressIntent == .open, let drag = actions.drag, hypot(point.x - pressPoint.x, point.y - pressPoint.y) > Self.dragSlack {
            isDragging = true
            isPressedIn = false
            showFace()
            drag(.began(pressPoint))
            drag(.moved(point))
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

    public override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if isPressingPin {
            isPressingPin = false
            isPinHighlighted = false
            updatePinContents()
            if !isLoading, pinCovers(local) {
                actions.pin()
            }
            return
        }
        if let tag = pressedTagName {
            pressedTagName = nil
            if !isLoading, tagHit(at: local) == tag {
                actions.pick(tag)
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
            actions.drag?(.ended)
            return
        }
        guard isPressing, !isLoading else {
            isPressing = false
            return
        }
        isPressing = false
        if bounds.contains(local) {
            if downIntent == .select || upIntent == .select || hasSelection {
                actions.select()
            } else if (downIntent == .openBeside || upIntent == .openBeside), let openBeside = actions.openBeside {
                openBeside()
            } else {
                actions.open()
            }
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard !isLoading else { return nil }
        let state = actions.menuState()
        let menu = NSMenu()
        if !state.isBatch, actions.openBeside != nil {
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
        if actions.newTag != nil || !state.tags.isEmpty {
            let tagItem = NSMenuItem(title: "Tag", action: nil, keyEquivalent: "")
            tagItem.image = NSImage(systemSymbolName: "number", accessibilityDescription: nil)
            let submenu = NSMenu()
            if actions.newTag != nil {
                let newTagItem = NSMenuItem(title: "New Tag…", action: #selector(addNewTag), keyEquivalent: "")
                newTagItem.target = self
                newTagItem.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
                submenu.addItem(newTagItem)
                if !state.tags.isEmpty {
                    submenu.addItem(.separator())
                }
            }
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
            if entry?.hasPreview == true {
                let copyImageItem = NSMenuItem(title: "Copy Image", action: #selector(copyImage), keyEquivalent: "")
                copyImageItem.target = self
                copyImageItem.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
                menu.addItem(copyImageItem)
            }

            let copyTextItem = NSMenuItem(title: "Copy Text", action: #selector(copyText), keyEquivalent: "")
            copyTextItem.target = self
            copyTextItem.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: nil)
            menu.addItem(copyTextItem)

            if entry?.hasLink == true {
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
        actions.toggleTag(tag, false)
    }

    @objc private func toggleMenuTag(_ sender: NSMenuItem) {
        guard !isLoading, let tag = sender.representedObject as? String else { return }
        actions.toggleTag(tag, sender.state != .on)
    }

    @objc private func addNewTag() {
        guard !isLoading else { return }
        actions.newTag?(self)
    }

    @objc private func toggleSelection() {
        guard !isLoading else { return }
        actions.select()
    }

    @objc private func openBeside() {
        guard !isLoading else { return }
        actions.openBeside?()
    }

    @objc private func copyText() {
        guard !isLoading else { return }
        actions.copyText()
    }

    @objc private func copyImage() {
        guard !isLoading else { return }
        actions.copyImage()
    }

    @objc private func copyLink() {
        guard !isLoading else { return }
        actions.copyLink()
    }

    @objc private func deleteCard() {
        actions.delete()
    }

    @objc private func togglePin() {
        guard !isLoading else { return }
        actions.pin()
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
        let hidden = isLoading || hasSelection || !(isPinned || isHovered)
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

    private func showsCaption(_ entry: GridCard) -> Bool {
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
            ? GridCard.ordered(tags, picked: picked, keepingLeading: hasLeadingOrigin)
            : tags
        iconTask?.cancel()
        iconTask = nil
        if hasLeadingOrigin, let appID = entry?.appID, let pictures {
            if let cached = pictures.cachedIcon(appID) {
                originIconImage = cached
            } else {
                originIconImage = nil
                let expectedID = entry?.id
                iconTask = Task { [weak self] in
                    let loaded = await pictures.loadIcon(appID)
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
        if abs(clipWidth - lastTagClipWidth) >= 0.5 {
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

    private func loadImage(for entry: GridCard, fetch: @escaping @Sendable (String, Int) async -> CGImage?) {
        guard let file = entry.image else {
            cancelImage()
            return
        }
        let maxSide = Self.imageSide(of: entry)
        let key = "\(file)-\(maxSide)"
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
            let made = await ImageCache.load(file, maxSide: maxSide) { await fetch(file, maxSide) }
            guard !Task.isCancelled, let self, self.loadedKey == key else { return }
            self.setImage(made)
        }
    }

    func cacheImage() {
        guard let entry, let file = entry.image, let loadedImage else { return }
        ImageCache.keep(loadedImage, for: file, maxSide: Self.imageSide(of: entry))
    }

    private static func imageSide(of entry: GridCard) -> Int {
        entry.isTall ? 900 : 600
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

    private func layoutFormat() {
        guard let format = entry?.format, let label = BadgeImages.format(format, isDark: isDark, scale: backingScale) else {
            formatLayer.contents = nil
            return
        }
        formatLayer.contentsScale = backingScale
        formatLayer.contents = label.image
        formatLayer.frame = NSRect(origin: CGPoint(x: Self.formatInset, y: Self.formatInset), size: label.size)
    }

    private func layoutImageLayers() {
        let host = imageClipLayer.bounds
        dimLayer.frame = host
        dividerLayer.frame = NSRect(x: 0, y: 0, width: host.width, height: 1)
        layoutFormat()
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
        let attributed = NSMutableAttributedString(string: text, attributes: [.font: excerptFont, .foregroundColor: colors.grayNS])
        for range in SearchWords.ranges(of: query, in: text) {
            attributed.addAttribute(.foregroundColor, value: colors.inkNS, range: range)
        }
        return attributed
    }
}
#endif
