#if os(macOS)
import AppKit
import RiverGrid
import RiverImages

@MainActor
final class GridScene {
    private static let wide = (0..<8).map { GridSample.picture(shade: CGFloat($0) / 8, size: CGSize(width: 600, height: 400)) }
    private static let tall = (0..<8).map { GridSample.picture(shade: CGFloat($0) / 8, size: CGSize(width: 450, height: 900)) }
    private static let icon = GridSample.picture(shade: 0.9, size: CGSize(width: 28, height: 28))

    let window: NSWindow
    let controller: GridController
    let presentation: GridPresentation
    var content = GridContent()

    init(_ presentation: GridPresentation = .grid, size: NSSize = NSSize(width: 1100, height: 780), isDark: Bool = false) {
        self.presentation = presentation
        let wide = Self.wide
        let tall = Self.tall
        let icon = Self.icon
        let pictures = GridPictures(
            fetchImage: { name, maxSide in
                let index = name.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 8 }
                return maxSide == 900 ? tall[index] : wide[index]
            },
            cachedIcon: { _ in icon }, loadIcon: { _ in icon }
        )
        controller = GridController(presentation: presentation, pictures: pictures)
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView!.wantsLayer = true
        window.contentView!.addSubview(controller.view)
        controller.view.frame = window.contentView!.bounds
        controller.view.autoresizingMask = [.width, .height]
        window.orderFrontRegardless()
        show()
    }

    var scroll: NSScrollView { controller.view as! NSScrollView }

    var room: CGFloat {
        let document = scroll.documentView!.frame
        let visible = scroll.contentView.bounds
        return max(0, presentation.row == nil ? document.height - visible.height : document.width - visible.width)
    }

    func show() {
        controller.update(content)
        draw()
    }

    func draw() {
        window.contentView!.layoutSubtreeIfNeeded()
        CATransaction.flush()
    }

    func scroll(to offset: CGFloat) {
        let place = min(max(offset, 0), room)
        scroll.contentView.scroll(to: presentation.row == nil ? NSPoint(x: 0, y: place) : NSPoint(x: place, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        draw()
    }
}
#endif
