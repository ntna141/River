import AppKit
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
        let tags: [MenuTag]
    }

    private static let dragSlack: CGFloat = 4
    private static let cornerRadius: CGFloat = 14
    private static let horizontalInset: CGFloat = 20
    private static let topInset: CGFloat = 20
    private static let bottomInset: CGFloat = 10
    private static let tagBarHeight: CGFloat = 24
    private static let tagSpacing: CGFloat = 10
    private static let chipSpacing: CGFloat = 5
    private static let chipHeight: CGFloat = 20
    private static let chipPadding: CGFloat = 7
    private static let pinReach: CGFloat = 5
    private static let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    private static let excerptFont = NSFont.systemFont(ofSize: 13)
    private static let tagFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let excerptLineHeight = ceil(excerptFont.ascender - excerptFont.descender + excerptFont.leading) + 4

    override var isFlipped: Bool { true }

    private let bodyView = FlippedView()
    private let contentView = FlippedView()
    private let imageHost = StillLayerView()
    private let imageLayer = CALayer()
    private let dimLayer = CALayer()
    private let dividerLayer = CALayer()
    private let titleField = LibraryCardView.makeLabel()
    private let excerptField = LibraryCardView.makeLabel()
    private let tagBar = FlippedView()
    private let tagScroller = TagScroller()
    private var tagButtons: [TagButton] = []
    private let originIcon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let pinButton = PinButton()
    private let selectionBadge = SelectionBadge()
    private let selectionRing = CALayer()
    private let pressView = PressView()

    private var entry: LibraryEntry?
    private var query = ""
    private var pickedTag: String?
    private var isLoading = false
    private var isSelected = false
    private var hasSelection = false
    private var onOpen: () -> Void = {}
    private var onSelect: () -> Void = {}
    private var onClearSelection: () -> Void = {}
    private var onPick: (String) -> Void = { _ in }
    private var onPin: () -> Void = {}
    private var onDrag: ((Drag) -> Void)?
    private var onDelete: () -> Void = {}
    private var onToggleTag: (String, Bool) -> Void = { _, _ in }
    private var onCopyText: () -> Void = {}
    private var onCopyLink: () -> Void = {}
    private var menuState: () -> MenuState = { MenuState(isBatch: false, deleteTitle: "Delete", tags: []) }
    private var loadedKey: String?
    private var loadedImage: CGImage?
    private var imageTask: Task<Void, Never>?
    private var isPressing = false
    private var isPressedIn = false
    private var isHovered = false
    private var isDragging = false
    private var pressSelects = false
    private var pressPoint = NSPoint.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        bodyView.wantsLayer = true
        bodyView.layer?.cornerRadius = Self.cornerRadius
        bodyView.layer?.cornerCurve = .continuous
        bodyView.layer?.masksToBounds = true
        bodyView.layer?.borderWidth = 1
        addSubview(bodyView)

        contentView.wantsLayer = true
        bodyView.addSubview(contentView)

        imageHost.wantsLayer = true
        imageHost.layer?.masksToBounds = true
        imageLayer.contentsGravity = .resize
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        dimLayer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull()]
        dividerLayer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
        imageHost.layer?.addSublayer(imageLayer)
        imageHost.layer?.addSublayer(dimLayer)
        imageHost.layer?.addSublayer(dividerLayer)
        contentView.addSubview(imageHost)

        titleField.maximumNumberOfLines = 2
        contentView.addSubview(titleField)
        contentView.addSubview(excerptField)

        tagBar.wantsLayer = true
        originIcon.imageScaling = .scaleProportionallyUpOrDown
        originIcon.isHidden = true
        tagBar.addSubview(originIcon)
        tagScroller.documentView = tagBar
        tagScroller.passOn = { [weak self] event in self?.nextResponder?.scrollWheel(with: event) }
        bodyView.addSubview(tagScroller)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isHidden = true
        bodyView.addSubview(spinner)

        bodyView.addSubview(pressView)

        selectionRing.borderWidth = 2
        selectionRing.cornerRadius = Self.cornerRadius
        selectionRing.cornerCurve = .continuous
        selectionRing.isHidden = true
        selectionRing.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "borderColor": NSNull(), "hidden": NSNull()]
        bodyView.layer?.addSublayer(selectionRing)

        pinButton.target = self
        pinButton.action = #selector(togglePin)
        pinButton.isHidden = true
        addSubview(pinButton)

        selectionBadge.isHidden = true
        addSubview(selectionBadge)

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        imageTask = nil
        isPressing = false
        isPressedIn = false
        isHovered = false
        isDragging = false
        pressSelects = false
        isSelected = false
        hasSelection = false
        pressView.show(.idle, animated: false)
        setLifted(false)
        applySelection()
        applyPin()
    }

    func configure(
        entry: LibraryEntry, library: Library, query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool,
        open: @escaping () -> Void, select: @escaping () -> Void, clearSelection: @escaping () -> Void,
        pick: @escaping (String) -> Void, pin: @escaping () -> Void,
        drag: ((Drag) -> Void)?, delete: @escaping () -> Void,
        toggleTag: @escaping (String, Bool) -> Void,
        copyText: @escaping () -> Void, copyLink: @escaping () -> Void,
        menuState: @escaping () -> MenuState
    ) {
        onOpen = open
        onSelect = select
        onClearSelection = clearSelection
        onPick = pick
        onPin = pin
        onDrag = drag
        onDelete = delete
        onToggleTag = toggleTag
        onCopyText = copyText
        onCopyLink = copyLink
        self.menuState = menuState

        let selectionChanged = isSelected != self.isSelected || hasSelection != self.hasSelection
        self.isSelected = isSelected
        self.hasSelection = hasSelection
        if selectionChanged {
            applySelection()
            applyPin()
        }

        let contentChanged = entry != self.entry || query != self.query || tag != self.pickedTag || isLoading != self.isLoading
        self.entry = entry
        self.query = query
        self.pickedTag = tag
        self.isLoading = isLoading

        guard contentChanged else { return }

        contentView.alphaValue = isLoading ? 0.5 : 1
        tagScroller.alphaValue = isLoading ? 0.5 : 1
        tagScroller.contentView.scroll(to: .zero)
        if isLoading {
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }

        switch entry.kind {
        case .text:
            cancelImage()
            imageHost.isHidden = true
            titleField.isHidden = false
            titleField.maximumNumberOfLines = 2
            excerptField.isHidden = false
            applyText()
        case .screen:
            titleField.isHidden = false
            titleField.maximumNumberOfLines = 1
            imageHost.isHidden = false
            let caption = showsCaption(entry)
            excerptField.isHidden = !caption
            excerptField.maximumNumberOfLines = entry.isTall ? 4 : 2
            dividerLayer.isHidden = false
            applyText()
            loadImage(for: entry, from: library)
        }

        configureTags(entry.tags, picked: tag)
        applyPin()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        applyText()
        if let entry {
            configureTags(entry.tags, picked: pickedTag)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func layout() {
        super.layout()
        bodyView.frame = bounds
        pressView.frame = bounds
        guard let entry else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        selectionRing.frame = bodyView.bounds
        let width = bounds.width
        let height = bounds.height
        let tagY = height - Self.bottomInset - Self.tagBarHeight
        let spinnerSize: CGFloat = 16
        let tagWidth = max(0, width - Self.horizontalInset * 2 - (isLoading ? spinnerSize + Self.tagSpacing : 0))
        tagScroller.frame = NSRect(x: Self.horizontalInset, y: tagY, width: tagWidth, height: Self.tagBarHeight)
        pinButton.frame = NSRect(
            x: width - Self.pinReach - PinButton.side / 2, y: Self.pinReach - PinButton.side / 2,
            width: PinButton.side, height: PinButton.side
        )
        selectionBadge.frame = NSRect(
            x: Self.pinReach - SelectionBadge.side / 2, y: Self.pinReach - SelectionBadge.side / 2,
            width: SelectionBadge.side, height: SelectionBadge.side
        )
        if isLoading {
            spinner.frame = NSRect(
                x: width - Self.horizontalInset - spinnerSize,
                y: tagY + (Self.tagBarHeight - spinnerSize) / 2,
                width: spinnerSize, height: spinnerSize
            )
        }
        layoutTags()

        let contentHeight = max(0, tagY)
        contentView.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)

        let textWidth = max(0, width - Self.horizontalInset * 2)
        switch entry.kind {
        case .text:
            let titleSize = titleField.sizeThatFits(NSSize(width: textWidth, height: 100))
            titleField.frame = NSRect(x: Self.horizontalInset, y: Self.topInset, width: textWidth, height: ceil(titleSize.height))
            let excerptY = titleField.frame.maxY + 10
            let remaining = max(0, contentHeight - excerptY - 8)
            excerptField.maximumNumberOfLines = max(1, Int((remaining + 4) / Self.excerptLineHeight))
            let excerptSize = excerptField.sizeThatFits(NSSize(width: textWidth, height: remaining))
            excerptField.frame = NSRect(
                x: Self.horizontalInset, y: excerptY, width: textWidth, height: min(ceil(excerptSize.height), remaining)
            )
        case .screen:
            let titleHeight = ceil(titleField.sizeThatFits(NSSize(width: textWidth, height: 100)).height)
            let captionHeight = showsCaption(entry) ? Self.excerptLineHeight * CGFloat(entry.isTall ? 4 : 2) + 4 : 0
            let textBottom = contentHeight - 4
            let titleY = textBottom - captionHeight - titleHeight
            let imageHeight = max(0, titleY - 12)
            imageHost.frame = NSRect(x: 0, y: 0, width: width, height: imageHeight)
            titleField.frame = NSRect(x: Self.horizontalInset, y: titleY, width: textWidth, height: titleHeight)
            if captionHeight > 0 {
                excerptField.frame = NSRect(
                    x: Self.horizontalInset, y: titleY + titleHeight + 4, width: textWidth, height: captionHeight - 4
                )
            }
            layoutImageLayers()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let selecting = Self.isSelectModifier(NSEvent.modifierFlags)
        if !selecting, !pinButton.isHidden, pinButton.covers(superview.map { convert(point, from: $0) } ?? point) {
            return pinButton
        }
        guard let hit = super.hitTest(point) else { return nil }
        if selecting || hasSelection {
            return self
        }
        return hit is TagButton ? hit : self
    }

    private static func isSelectModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.shift) || flags.contains(.command)
    }

    static func viewUnderPointer(in window: NSWindow?) -> NSView? {
        guard let window, window.isKeyWindow, let content = window.contentView else { return nil }
        let pointer = window.mouseLocationOutsideOfEventStream
        return content.hitTest(content.superview?.convert(pointer, from: nil) ?? pointer)
    }

    func hover(over pointed: NSView?) {
        setHovered(pointed.map { $0 === self || $0.isDescendant(of: self) } ?? false)
        pinButton.isPointed = pointed === pinButton
    }

    private func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        showFace()
        applyPin()
    }

    private func showFace() {
        pressView.show(isPressedIn ? .pressed : isHovered ? .hovered : .idle)
    }

    override func scrollWheel(with event: NSEvent) {
        if tagScroller.frame.contains(convert(event.locationInWindow, from: nil)) {
            tagScroller.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLoading else { return }
        isPressing = true
        isPressedIn = true
        pressSelects = Self.isSelectModifier(event.modifierFlags)
        pressPoint = event.locationInWindow
        showFace()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressing else { return }
        let point = event.locationInWindow
        if isDragging {
            onDrag?(.moved(point))
            return
        }
        if !pressSelects, let onDrag, hypot(point.x - pressPoint.x, point.y - pressPoint.y) > Self.dragSlack {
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
        let shouldSelect = pressSelects || Self.isSelectModifier(event.modifierFlags)
        pressSelects = false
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
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            if shouldSelect {
                onSelect()
            } else if hasSelection {
                onClearSelection()
            } else {
                onOpen()
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isLoading else { return nil }
        let state = menuState()
        let menu = NSMenu()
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
        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        let deleteItem = NSMenuItem(title: state.deleteTitle, action: #selector(deleteCard), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        menu.addItem(deleteItem)
        return menu
    }

    @objc private func toggleMenuTag(_ sender: NSMenuItem) {
        guard !isLoading, let tag = sender.representedObject as? String else { return }
        onToggleTag(tag, sender.state != .on)
    }

    @objc private func copyText() {
        guard !isLoading else { return }
        onCopyText()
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
        selectionRing.isHidden = !isSelected
        selectionBadge.isHidden = !isSelected
        selectionBadge.needsDisplay = true
    }

    private func applyPin() {
        let isPinned = entry?.isPinned == true
        pinButton.isHidden = isLoading || hasSelection || !(isPinned || isHovered)
        pinButton.isPinned = isPinned
    }

    @objc private func pickTag(_ sender: TagButton) {
        guard !isLoading else { return }
        onPick(sender.tagName)
    }

    private func showsCaption(_ entry: LibraryEntry) -> Bool {
        entry.isSnippet && entry.excerpt.split { !$0.isLetter }.filter { $0.count >= 2 }.count >= 4
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bodyView.layer?.backgroundColor = Palette.cardColor.cgColor
            bodyView.layer?.borderColor = Palette.lineColor.cgColor
            imageHost.layer?.backgroundColor = Palette.chipColor.cgColor
            dimLayer.backgroundColor = Palette.dimColor.cgColor
            dividerLayer.backgroundColor = Palette.lineColor.cgColor
            pressView.fill.backgroundColor = Palette.chipColor.cgColor
            pressView.rim.borderColor = Palette.rimColor.cgColor
            selectionRing.borderColor = Palette.inkColor.cgColor
            selectionBadge.needsDisplay = true
            CATransaction.commit()
        }
    }

    private func applyText() {
        guard let entry else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 1
            style.lineBreakMode = .byWordWrapping
            titleField.attributedStringValue = NSAttributedString(
                string: entry.title,
                attributes: [
                    .font: Self.titleFont,
                    .kern: -0.14,
                    .paragraphStyle: style,
                    .foregroundColor: Palette.inkColor,
                ]
            )
            if entry.kind == .text || showsCaption(entry) {
                excerptField.attributedStringValue = Self.excerptString(entry.excerpt, query: query)
            }
        }
    }

    private func configureTags(_ tags: [String], picked: String?) {
        while tagButtons.count < tags.count {
            let button = TagButton()
            button.target = self
            button.action = #selector(pickTag(_:))
            tagBar.addSubview(button)
            tagButtons.append(button)
        }
        let topics = Set(entry?.topics ?? [])
        originIcon.image = entry?.appID.flatMap(AppIcons.icon(for:))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (index, button) in tagButtons.enumerated() {
                if index < tags.count {
                    let tag = tags[index]
                    let isPicked = tag == picked
                    button.tagName = tag
                    button.isChip = topics.contains(tag)
                    let color = button.isChip
                        ? (isPicked ? Palette.pageColor : Palette.bodyColor)
                        : (isPicked ? Palette.inkColor : Palette.grayColor)
                    button.attributedTitle = NSAttributedString(
                        string: button.isChip ? "#\(tag)" : tag,
                        attributes: [.font: Self.tagFont, .foregroundColor: color]
                    )
                    button.layer?.backgroundColor = button.isChip
                        ? (isPicked ? Palette.inkColor : Palette.chipColor).cgColor
                        : nil
                    button.isHidden = false
                } else {
                    button.isHidden = true
                }
            }
        }
    }

    private func layoutTags() {
        var x: CGFloat = 0
        let height = Self.tagBarHeight
        let count = entry?.tags.count ?? 0
        let hasOrigin = count > 0 && !tagButtons[0].isChip
        originIcon.isHidden = !(hasOrigin && originIcon.image != nil)
        if !originIcon.isHidden {
            let side: CGFloat = 14
            originIcon.frame = NSRect(x: 0, y: (height - side) / 2, width: side, height: side)
            x = side + 5
        }
        for (index, button) in tagButtons.enumerated() {
            guard index < count else {
                button.isHidden = true
                continue
            }
            let text = button.attributedTitle.size()
            let size = button.isChip
                ? NSSize(width: ceil(text.width) + Self.chipPadding * 2, height: Self.chipHeight)
                : NSSize(width: ceil(text.width) + 2, height: Self.chipHeight)
            button.isHidden = false
            button.frame = NSRect(x: x, y: (height - size.height) / 2, width: size.width, height: size.height)
            x += size.width + (button.isChip ? Self.chipSpacing : Self.tagSpacing)
        }
        let used = count > 0 ? x - (tagButtons[count - 1].isChip ? Self.chipSpacing : Self.tagSpacing) : x
        tagBar.frame = NSRect(x: 0, y: 0, width: max(ceil(used), tagScroller.bounds.width), height: height)
        tagScroller.updateFade()
    }

    private func loadImage(for entry: LibraryEntry, from library: Library) {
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
            let made = await ImageCache.load(file: file, maxSide: maxSide, from: library)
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
        let host = imageHost.bounds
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

    private static func makeLabel() -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: "")
        field.isEditable = false
        field.isSelectable = false
        field.drawsBackground = false
        field.isBezeled = false
        field.lineBreakMode = .byWordWrapping
        field.cell?.truncatesLastVisibleLine = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private static func excerptString(_ text: String, query: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.lineBreakMode = .byWordWrapping
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [.font: excerptFont, .paragraphStyle: style, .foregroundColor: Palette.grayColor]
        )
        let words = query.split(whereSeparator: \.isWhitespace).filter { $0.count > 1 }
        guard !words.isEmpty else { return attributed }
        let source = text as NSString
        let full = NSRange(location: 0, length: source.length)
        for word in words {
            let term = String(word)
            var search = full
            while search.length > 0 {
                let found = source.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: search)
                if found.location == NSNotFound { break }
                attributed.addAttribute(.foregroundColor, value: Palette.inkColor, range: found)
                let next = found.location + found.length
                search = NSRange(location: next, length: full.length - next)
            }
        }
        return attributed
    }
}

private final class StillLayerView: NSView {
    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }
}

private final class TagButton: NSButton {
    var tagName = ""
    var isChip = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }
}

private final class PinButton: NSButton {
    static let side: CGFloat = 34
    static let badge: CGFloat = 22

    var isPinned = false {
        didSet {
            guard isPinned != oldValue else { return }
            describe()
            needsDisplay = true
        }
    }

    var isPointed = false {
        didSet {
            if isPointed != oldValue {
                needsDisplay = true
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        focusRingType = .none
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    func covers(_ point: NSPoint) -> Bool {
        hypot(point.x - frame.midX, point.y - frame.midY) <= Self.badge / 2 + 3
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let circle = NSRect(
            x: bounds.midX - Self.badge / 2, y: bounds.midY - Self.badge / 2, width: Self.badge, height: Self.badge
        )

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
        context.rotate(by: .pi / 4)
        glyph.draw(
            in: NSRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height),
            from: .zero, operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1, respectFlipped: true, hints: nil
        )
        context.restoreGState()
    }

    private func describe() {
        let title = isPinned ? "Unpin" : "Pin"
        toolTip = title
        setAccessibilityLabel(title)
    }
}

private final class SelectionBadge: NSView {
    static let side: CGFloat = 34
    static let badge: CGFloat = 22

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let circle = NSRect(
            x: bounds.midX - Self.badge / 2, y: bounds.midY - Self.badge / 2, width: Self.badge, height: Self.badge
        )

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
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
        )
    }
}

private final class TagScroller: NSScrollView {
    private static let fade: CGFloat = 14

    var passOn: (NSEvent) -> Void = { _ in }
    private var isSideways = false
    private let fadeMask = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        contentView.drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .allowed
        wantsLayer = true
        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fadeMask.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    override func scrollWheel(with event: NSEvent) {
        let isStart = event.phase == .began || event.phase == .mayBegin || (event.phase.isEmpty && event.momentumPhase.isEmpty)
        if isStart {
            isSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && canScroll
        }
        if isSideways {
            super.scrollWheel(with: event)
        } else {
            passOn(event)
        }
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateFade()
    }

    private var canScroll: Bool {
        (documentView?.frame.width ?? 0) > bounds.width + 0.5
    }

    func updateFade() {
        guard canScroll, bounds.width > 0, let width = documentView?.frame.width else {
            layer?.mask = nil
            return
        }
        let offset = contentView.bounds.minX
        let leading = offset > 0.5 ? Self.fade / bounds.width : 0
        let trailing = offset + bounds.width < width - 0.5 ? Self.fade / bounds.width : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = bounds
        fadeMask.locations = [0, NSNumber(value: Double(leading)), NSNumber(value: Double(1 - trailing)), 1]
        layer?.mask = fadeMask
        CATransaction.commit()
    }
}

private final class PressView: NSView {
    enum Face {
        case idle, hovered, pressed
    }

    let fill = CALayer()
    let rim = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        fill.opacity = 0
        fill.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull()]
        layer?.addSublayer(fill)
        rim.opacity = 0
        rim.borderWidth = 1
        rim.cornerRadius = 14
        rim.cornerCurve = .continuous
        rim.actions = ["bounds": NSNull(), "position": NSNull(), "borderColor": NSNull()]
        layer?.addSublayer(rim)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }

    override func layout() {
        super.layout()
        fill.frame = bounds
        rim.frame = bounds
    }

    func show(_ face: Face, animated: Bool = true) {
        let tint: Float = switch face {
        case .idle: 0
        case .hovered: 0.45
        case .pressed: 1
        }
        let edge: Float = face == .idle ? 0 : 1
        guard fill.opacity != tint || rim.opacity != edge else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(face == .pressed ? 0.06 : face == .hovered ? 0.12 : 0.2)
        fill.opacity = tint
        rim.opacity = edge
        CATransaction.commit()
    }
}

struct NewNoteCard: View {
    let create: () -> Void

    var body: some View {
        Button(action: create) {
            VStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .light))
                Text("New note")
                    .font(.system(size: 13, weight: .semibold))
                    .kerning(-0.13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(NewNoteButtonStyle())
        .accessibilityLabel("New note")
    }
}

private struct NewNoteButtonStyle: ButtonStyle {
    private static let shape = RoundedRectangle(cornerRadius: 14)
    private static let dash = StrokeStyle(lineWidth: 1.5, dash: [6, 5])

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .foregroundStyle(isHovered ? Palette.ink : Palette.gray)
                .background(isHovered ? Palette.chip : .clear, in: Self.shape)
                .overlay(Self.shape.strokeBorder(isHovered ? Palette.gray : Palette.faint, style: Self.dash))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Self.shape)
        }
    }
}

@MainActor
enum ImageCache {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private static var inflight: [NSString: Task<CGImage?, Never>] = [:]
    private static let gate = DecodeGate(limit: 3)

    static func image(for file: FileID, maxSide: Int) -> CGImage? {
        cache.object(forKey: key(file, maxSide: maxSide))
    }

    static func load(file: FileID, maxSide: Int, from library: Library) async -> CGImage? {
        let cacheKey = key(file, maxSide: maxSide)
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        if let existing = inflight[cacheKey] {
            return await existing.value
        }
        let task = Task<CGImage?, Never> {
            guard await gate.acquire(urgent: true) else { return nil }
            let image = try? await library.thumbnail(of: file, maxSide: maxSide)
            await gate.release()
            return image
        }
        inflight[cacheKey] = task
        let made = await task.value
        if inflight[cacheKey] == task {
            inflight[cacheKey] = nil
            if let made {
                cache.setObject(made, forKey: cacheKey, cost: made.bytesPerRow * made.height)
            }
        }
        return made
    }

    static func prefetch(file: FileID, maxSide: Int, from library: Library) async {
        let cacheKey = key(file, maxSide: maxSide)
        guard cache.object(forKey: cacheKey) == nil, inflight[cacheKey] == nil else { return }
        guard await gate.acquire(urgent: false) else { return }
        if Task.isCancelled || cache.object(forKey: cacheKey) != nil || inflight[cacheKey] != nil {
            await gate.release()
            return
        }
        let task = Task<CGImage?, Never> {
            let image = try? await library.thumbnail(of: file, maxSide: maxSide)
            await gate.release()
            return image
        }
        inflight[cacheKey] = task
        let made = await task.value
        if inflight[cacheKey] == task {
            inflight[cacheKey] = nil
            if let made {
                cache.setObject(made, forKey: cacheKey, cost: made.bytesPerRow * made.height)
            }
        }
    }

    static func clear() {
        for task in inflight.values {
            task.cancel()
        }
        inflight.removeAll()
        cache.removeAllObjects()
    }

    private static func key(_ file: FileID, maxSide: Int) -> NSString {
        "\(file.rawValue)-\(maxSide)" as NSString
    }
}

private actor DecodeGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let limit: Int
    private var active = 0
    private var urgentWaiters: [Waiter] = []
    private var backgroundWaiters: [Waiter] = []

    init(limit: Int) {
        self.limit = limit
    }

    func acquire(urgent: Bool) async -> Bool {
        if !urgent && Task.isCancelled {
            return false
        }
        if active < limit {
            active += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !urgent && Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                if active < limit {
                    active += 1
                    continuation.resume(returning: true)
                    return
                }
                let waiter = Waiter(id: id, continuation: continuation)
                if urgent {
                    urgentWaiters.append(waiter)
                } else {
                    backgroundWaiters.append(waiter)
                }
            }
        } onCancel: {
            if !urgent {
                Task { await self.cancelBackground(id) }
            }
        }
    }

    func release() {
        if !urgentWaiters.isEmpty {
            urgentWaiters.removeFirst().continuation.resume(returning: true)
        } else if !backgroundWaiters.isEmpty {
            backgroundWaiters.removeFirst().continuation.resume(returning: true)
        } else {
            active -= 1
        }
    }

    private func cancelBackground(_ id: UUID) {
        guard let index = backgroundWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = backgroundWaiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }
}

struct Thumbnail: View {
    let library: Library
    let file: FileID
    let maxSide: Int
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image = image ?? ImageCache.image(for: file, maxSide: maxSide) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Palette.chip
            }
        }
        .task(id: "\(file.rawValue)-\(maxSide)") {
            image = await ImageCache.load(file: file, maxSide: maxSide, from: library)
        }
    }
}

struct TagLine: View {
    let tags: [String]
    let picked: String?
    let pick: (String) -> Void

    var body: some View {
        FittingRow(spacing: 10) {
            ForEach(Array(tags.enumerated()), id: \.element) { place, tag in
                Button(place == 0 ? tag : "#\(tag)") { pick(tag) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tag == picked ? Palette.ink : Palette.gray)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

struct FittingRow: Layout {
    var spacing: CGFloat

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) -> CGSize {
        let natural = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: min(natural, proposal.width ?? natural), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) {
        var x = bounds.minX
        var fits = true
        for (subview, size) in zip(subviews, sizes) {
            fits = fits && x + size.width <= bounds.maxX + 0.5
            let point = fits ? CGPoint(x: x, y: bounds.midY) : CGPoint(x: bounds.maxX + 10_000, y: bounds.midY)
            subview.place(at: point, anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }
}

@MainActor
enum Highlight {
    static func text(_ text: String, query: String) -> AttributedString {
        var shown = AttributedString(text)
        shown.foregroundColor = Palette.gray
        for word in query.split(whereSeparator: \.isWhitespace) where word.count > 1 {
            var from = shown.startIndex
            while from < shown.endIndex, let found = shown[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                shown[found].foregroundColor = Palette.ink
                from = found.upperBound
            }
        }
        return shown
    }
}
