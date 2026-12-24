#if os(macOS)
import AppKit

class GridScrollView: NSScrollView {
    private static let fade: CGFloat = 18

    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    private let isHorizontal: Bool
    private let fadeMask = CAGradientLayer()

    init(isHorizontal: Bool) {
        self.isHorizontal = isHorizontal
        super.init(frame: .zero)
        wantsLayer = true
        if isHorizontal {
            fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
            fadeMask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            fadeMask.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateFade()
    }

    func updateFade() {
        guard isHorizontal else { return }
        guard bounds.width > 0, let width = documentView?.frame.width, width > bounds.width + 0.5 else {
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

final class HorizontalGridScrollView: GridScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    init() {
        super.init(isHorizontal: true)
    }

    override func scrollWheel(with event: NSEvent) {
        if !event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaX) < 0.01, abs(event.scrollingDeltaY) > 0.01 {
            let origin = contentView.bounds.origin
            let maxX = max(0, (documentView?.frame.width ?? 0) - bounds.width)
            let nextX = min(max(0, origin.x - event.scrollingDeltaY * 18), maxX)
            contentView.scroll(to: NSPoint(x: nextX, y: 0))
            reflectScrolledClipView(contentView)
            return
        }
        super.scrollWheel(with: event)
    }
}

final class GridCollectionView: NSCollectionView {
    var onBackgroundClick: () -> Void = {}

    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onBackgroundClick()
    }
}

final class HiddenScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func draw(_ dirtyRect: NSRect) {}

    override func drawKnob() {}

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}

final class HiddenHorizontalScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        0
    }

    override func draw(_ dirtyRect: NSRect) {}

    override func drawKnob() {}

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}
#endif
