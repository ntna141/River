#if os(macOS)
import CoreText
import os
import QuartzCore

final class CardTextLayer: CALayer {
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

final class CardTagLayer: CALayer {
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
#endif
