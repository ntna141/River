import CoreText
import os
import QuartzCore

class CardDrawingLayer: CALayer {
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

    func clearBacking() {
        contents = nil
    }

    func redrawIfCleared() {
        if contents == nil, !isHidden, !frame.isEmpty {
            setNeedsDisplay()
        }
    }

    fileprivate func prepare(_ context: CGContext) {
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(false)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    }
}

final class CardTextLayer: CardDrawingLayer {
    struct DrawnLine: @unchecked Sendable {
        let line: CTLine
        let x: CGFloat
        let baseline: CGFloat
    }

    private let state = OSAllocatedUnfairLock(initialState: [DrawnLine]())

    func update(_ lines: [DrawnLine]) {
        state.withLock { $0 = lines }
        setNeedsDisplay()
    }

    override func draw(in context: CGContext) {
        let lines = state.withLock { $0 }
        guard !lines.isEmpty else { return }
        prepare(context)
        for line in lines {
            context.textPosition = CGPoint(x: line.x, y: line.baseline)
            CTLineDraw(line.line, context)
        }
    }
}

final class CardTagLayer: CardDrawingLayer {
    struct Chip: Sendable {
        let frame: CGRect
        let corner: CGFloat
        let color: CGColor
    }

    struct Drawing: @unchecked Sendable {
        var icon: CGImage?
        var iconFrame = CGRect.zero
        var chips: [Chip] = []
        var lines: [CardTextLayer.DrawnLine] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: Drawing())

    func update(_ drawing: Drawing) {
        state.withLock { $0 = drawing }
        setNeedsDisplay()
    }

    override func draw(in context: CGContext) {
        let drawing = state.withLock { $0 }
        guard !drawing.lines.isEmpty else { return }
        prepare(context)
        if let icon = drawing.icon {
            context.saveGState()
            context.translateBy(x: drawing.iconFrame.minX, y: drawing.iconFrame.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(icon, in: CGRect(origin: .zero, size: drawing.iconFrame.size))
            context.restoreGState()
        }
        for chip in drawing.chips {
            context.setFillColor(chip.color)
            context.addPath(CGPath(roundedRect: chip.frame, cornerWidth: chip.corner, cornerHeight: chip.corner, transform: nil))
            context.fillPath()
        }
        for line in drawing.lines {
            context.textPosition = CGPoint(x: line.x, y: line.baseline)
            CTLineDraw(line.line, context)
        }
    }
}
