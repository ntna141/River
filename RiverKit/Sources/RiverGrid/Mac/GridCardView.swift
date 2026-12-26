#if os(macOS)
import AppKit
import QuartzCore

@MainActor
public final class GridCardView: NSView {
    enum Drag {
        case began(NSPoint)
        case moved(NSPoint)
        case ended
    }

    struct Actions {
        var open: () -> Void = {}
        var openBeside: (() -> Void)?
        var select: () -> Void = {}
        var pick: (String) -> Void = { _ in }
        var pin: () -> Void = {}
        var drag: ((Drag) -> Void)?
        var menu: () -> CardMenu? = { nil }
        var perform: (CardMenu.Action, GridCardView) -> Void = { _, _ in }
    }

    private enum Intent {
        case open, openBeside, select
    }

    private enum Press {
        case none
        case card(Intent, from: NSPoint, isInside: Bool)
        case pin(isInside: Bool)
        case tag(String)
        case dragging
    }

    private enum Hover {
        case none, card, pin
    }

    private static let dragSlack: CGFloat = 4
    private static let spinnerSide: CGFloat = 16
    private static let spinnerGap: CGFloat = 10

    public override class var isCompatibleWithResponsiveScrolling: Bool { true }
    public override var isFlipped: Bool { true }

    private lazy var face = CardFace(style: .wide, scale: 2) { [weak self] in self?.needsLayout = true }
    private let pressFillLayer = CALayer()
    private let pressRimLayer = CALayer()
    private var spinner: NSProgressIndicator?
    private var actions = Actions()
    private var press = Press.none
    private var hover = Hover.none
    private var isScrollingTags = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let layer else { return }
        layer.actions = CardFace.stillActions
        face.install(in: layer, badgesIn: layer)
        for pressLayer in [pressFillLayer, pressRimLayer] {
            pressLayer.opacity = 0
            pressLayer.actions = CardFace.stillActions.filter { $0.key != "opacity" }
            face.bodyLayer.insertSublayer(pressLayer, below: face.ringLayer)
        }
        pressRimLayer.borderWidth = 1
        pressRimLayer.cornerRadius = CardStyle.corner
        pressRimLayer.cornerCurve = .continuous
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
        press = .none
        setHover(.none)
        showPress(animated: false)
        isScrollingTags = false
        setLifted(false)
        face.reset()
    }

    func didEndDisplaying() {
        face.didEndDisplaying()
    }

    func willDisplay() {
        face.willDisplay()
    }

    func cacheImage() {
        face.keepPicture()
    }

    func restyle(_ style: CardStyle) {
        face.restyle(style)
    }

    func configure(
        entry: GridCard, style: CardStyle, pictures: CardPictures, query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool, actions: Actions
    ) {
        self.actions = actions
        face.show(
            entry, style: style, pictures: pictures, query: query, tag: tag, isLoading: isLoading, isSelected: isSelected, hasSelection: hasSelection
        )
        showSpinner(isLoading)
    }

    private func showSpinner(_ isShown: Bool) {
        guard isShown != (spinner != nil) else { return }
        if isShown {
            let added = NSProgressIndicator()
            added.style = .spinning
            added.controlSize = .small
            addSubview(added)
            added.startAnimation(nil)
            spinner = added
        } else {
            spinner?.stopAnimation(nil)
            spinner?.removeFromSuperview()
            spinner = nil
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    private func applyAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        face.setAppearance(isDark: isDark, scale: window?.backingScaleFactor ?? 2)
        let colors = CardColors.forMode(isDark: isDark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressFillLayer.backgroundColor = colors.chip
        pressRimLayer.borderColor = colors.rim
        CATransaction.commit()
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressFillLayer.frame = bounds
        pressRimLayer.frame = bounds
        CATransaction.commit()
        face.layout(in: bounds, besideTags: spinner == nil ? 0 : Self.spinnerSide + Self.spinnerGap)
        spinner?.frame = NSRect(
            x: bounds.width - face.style.inset - Self.spinnerSide, y: face.tagRow.midY - Self.spinnerSide / 2,
            width: Self.spinnerSide, height: Self.spinnerSide
        )
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        let isModified = !NSEvent.modifierFlags.isDisjoint(with: [.shift, .command])
        return bounds.contains(local) || (!isModified && isOverPin(local)) ? self : nil
    }

    private func isOverPin(_ point: NSPoint) -> Bool {
        let pin = face.pinLayer
        return !pin.isHidden && hypot(point.x - pin.frame.midX, point.y - pin.frame.midY) <= CardBadges.circle / 2 + 3
    }

    public func canScrollTags(at windowPoint: NSPoint, forward: Bool) -> Bool {
        let (offset, room) = face.tagScroll
        guard room > 0.5, face.tagRow.contains(convert(windowPoint, from: nil)) else { return false }
        return forward ? offset < room - 0.5 : offset > 0.5
    }

    private func intent(for flags: NSEvent.ModifierFlags) -> Intent {
        if flags.contains(.shift) {
            return .select
        }
        if flags.contains(.command), !face.hasSelection, actions.openBeside != nil {
            return .openBeside
        }
        return .open
    }

    func hover(at point: NSPoint?) {
        guard let point else {
            setHover(.none)
            return
        }
        setHover(isOverPin(point) ? .pin : bounds.contains(point) ? .card : .none)
    }

    private func setHover(_ next: Hover) {
        guard next != hover else { return }
        hover = next
        toolTip = next == .pin ? (face.card?.isPinned == true ? "Unpin" : "Pin") : nil
        showPress()
    }

    private func setPress(_ next: Press) {
        press = next
        showPress()
    }

    private func showPress(animated: Bool = true) {
        face.pin = switch (press, hover) {
        case (.pin(isInside: true), _): .pressed
        case (_, .pin): .pointed
        case (_, .card): .shown
        case (_, .none): .hidden
        }
        let isPressed = if case .card(_, _, isInside: true) = press { true } else { false }
        let isHovered = hover != .none
        let fill: Float = isPressed ? 1 : isHovered ? 0.45 : 0
        let rim: Float = isPressed || isHovered ? 1 : 0
        guard pressFillLayer.opacity != fill || pressRimLayer.opacity != rim else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(isPressed ? 0.06 : isHovered ? 0.12 : 0.2)
        pressFillLayer.opacity = fill
        pressRimLayer.opacity = rim
        CATransaction.commit()
    }

    public override func scrollWheel(with event: NSEvent) {
        let (offset, room) = face.tagScroll
        guard room > 0.5, face.tagRow.contains(convert(event.locationInWindow, from: nil)) else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began || event.phase == .mayBegin || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            isScrollingTags = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        guard isScrollingTags else {
            super.scrollWheel(with: event)
            return
        }
        face.scrollTags(to: offset - event.scrollingDeltaX * (event.hasPreciseScrollingDeltas ? 1 : 12))
        if [.ended, .cancelled].contains(event.phase) || [.ended, .cancelled].contains(event.momentumPhase) {
            isScrollingTags = false
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard !face.isLoading else { return }
        let point = convert(event.locationInWindow, from: nil)
        let intent = intent(for: event.modifierFlags)
        if intent == .open, isOverPin(point) {
            setPress(.pin(isInside: true))
        } else if intent == .open, !face.hasSelection, let tag = face.tag(at: point) {
            setPress(.tag(tag))
        } else {
            setPress(.card(intent, from: event.locationInWindow, isInside: true))
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let place = event.locationInWindow
        let point = convert(place, from: nil)
        switch press {
        case .none, .tag:
            break
        case .pin:
            setPress(.pin(isInside: isOverPin(point)))
        case .dragging:
            actions.drag?(.moved(place))
        case .card(.open, let start, _) where actions.drag != nil && hypot(place.x - start.x, place.y - start.y) > Self.dragSlack:
            setPress(.dragging)
            actions.drag?(.began(start))
            actions.drag?(.moved(place))
        case .card(let intent, let start, _):
            setPress(.card(intent, from: start, isInside: bounds.contains(point)))
        }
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
            ? CGPath(roundedRect: bounds, cornerWidth: CardStyle.corner, cornerHeight: CardStyle.corner, transform: nil)
            : nil
        CATransaction.commit()
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let ended = press
        setPress(.none)
        if case .dragging = ended {
            actions.drag?(.ended)
            return
        }
        guard !face.isLoading else { return }
        switch ended {
        case .none, .dragging:
            break
        case .pin:
            if isOverPin(point) { actions.pin() }
        case .tag(let tag):
            if face.tag(at: point) == tag { actions.pick(tag) }
        case .card(let start, _, _):
            guard bounds.contains(point) else { return }
            let intents = [start, intent(for: event.modifierFlags)]
            if face.hasSelection || intents.contains(.select) {
                actions.select()
            } else if intents.contains(.openBeside), let openBeside = actions.openBeside {
                openBeside()
            } else {
                actions.open()
            }
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard !face.isLoading, let card = actions.menu() else { return nil }
        let menu = NSMenu()
        for section in card.sections {
            if !menu.items.isEmpty {
                menu.addItem(.separator())
            }
            for element in section {
                switch element {
                case .item(let item):
                    menu.addItem(menuItem(item))
                case .submenu(let title, let symbol, let sections):
                    let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    parent.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                    let submenu = NSMenu()
                    for items in sections {
                        if !submenu.items.isEmpty {
                            submenu.addItem(.separator())
                        }
                        for item in items {
                            submenu.addItem(menuItem(item))
                        }
                    }
                    parent.submenu = submenu
                    menu.addItem(parent)
                }
            }
        }
        return menu
    }

    private func menuItem(_ item: CardMenu.Item) -> NSMenuItem {
        let shown = NSMenuItem(title: item.title, action: #selector(performMenuItem(_:)), keyEquivalent: "")
        shown.target = self
        shown.image = item.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        shown.state = switch item.mark {
        case .off: .off
        case .mixed: .mixed
        case .on: .on
        }
        shown.representedObject = item.action
        return shown
    }

    @objc private func performMenuItem(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? CardMenu.Action, !face.isLoading || action == .delete else { return }
        actions.perform(action, self)
    }
}
#endif
