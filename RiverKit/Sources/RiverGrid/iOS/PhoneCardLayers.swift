#if os(iOS)
import CoreText
import os
import QuartzCore

final class CardTextLayer: CALayer {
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

final class CardTagLayer: CALayer {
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
#endif
