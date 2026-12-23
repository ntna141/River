#if os(iOS)
import RiverGrid
import UIKit

@MainActor
final class PhoneGridScene {
    private static let wide = (0..<8).map { GridSample.picture(shade: CGFloat($0) / 8, size: CGSize(width: 600, height: 400)) }
    private static let tall = (0..<8).map { GridSample.picture(shade: CGFloat($0) / 8, size: CGSize(width: 450, height: 900)) }

    let window: UIWindow
    let controller: PhoneGridController
    let grid: UICollectionView
    var content = PhoneGridContent()

    init(in scene: UIWindowScene, size: CGSize = CGSize(width: 402, height: 874), isDark: Bool = false) throws {
        let wide = Self.wide
        let tall = Self.tall
        controller = PhoneGridController(pictures: PhoneGridPictures { name, maxSide in
            let index = name.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 8 }
            return maxSide == 900 ? tall[index] : wide[index]
        })
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = isDark ? .dark : .light
        window.rootViewController = controller
        window.makeKeyAndVisible()
        guard let grid = controller.view.subviews.lazy.compactMap({ $0 as? UICollectionView }).first else {
            throw Wrong(reason: "the grid has no collection view")
        }
        self.grid = grid
        content.userTags = GridSample.tags
    }

    func show() {
        controller.update(content)
        draw()
    }

    func draw() {
        window.layoutIfNeeded()
        CATransaction.flush()
    }

    func scroll(to offset: CGFloat) {
        let top = -grid.adjustedContentInset.top
        let room = grid.contentSize.height + grid.adjustedContentInset.bottom - grid.bounds.height
        grid.contentOffset.y = min(max(offset + top, top), max(top, room))
        draw()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}
#endif
