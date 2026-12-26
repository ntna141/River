#if os(iOS)
import UIKit

@MainActor
final class PhoneCardView: UIView, UIGestureRecognizerDelegate {
    private static let tagReach = CGSize(width: 2, height: 6)

    let bodyView = UIView()
    private(set) lazy var tagScrollGesture = UIPanGestureRecognizer(target: self, action: #selector(handleTagPan(_:)))
    private lazy var face = CardFace(style: .phoneGrid, scale: 3) { [weak self] in self?.setNeedsLayout() }
    private var tagScrollStart: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        backgroundColor = .clear
        layer.actions = CardFace.stillActions

        bodyView.clipsToBounds = false
        bodyView.isUserInteractionEnabled = false
        bodyView.layer.actions = CardFace.stillActions
        addSubview(bodyView)
        face.install(in: bodyView.layer, badgesIn: layer)

        tagScrollGesture.delegate = self
        addGestureRecognizer(tagScrollGesture)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func prepareForReuse() {
        face.reset()
        setPressed(false, animated: false)
    }

    func didEndDisplaying() {
        face.didEndDisplaying()
    }

    func willDisplay() {
        face.willDisplay()
    }

    func setPressed(_ pressed: Bool, animated: Bool = true) {
        let targetTransform = pressed ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
        let targetAlpha: CGFloat = pressed ? 0.88 : 1
        guard transform != targetTransform || alpha != targetAlpha else { return }
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.transform = targetTransform
                self.alpha = targetAlpha
            }
        } else {
            transform = targetTransform
            alpha = targetAlpha
        }
    }

    func configure(
        entry: GridCard, style: CardStyle, pictures: CardPictures, query: String, activeTag: String?, isSelected: Bool, hasSelection: Bool
    ) {
        face.show(
            entry, style: style, pictures: pictures, query: query, tag: activeTag, isSelected: isSelected, hasSelection: hasSelection
        )
    }

    func tagHit(at point: CGPoint) -> String? {
        face.tag(at: point, reach: Self.tagReach)
    }

    func canHandleHorizontalTagPan(at point: CGPoint) -> Bool {
        face.style == .phoneList && face.tagScroll.room > 0.5 && face.tagRow.insetBy(dx: 0, dy: -Self.tagReach.height).contains(point)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === tagScrollGesture else { return true }
        guard canHandleHorizontalTagPan(at: tagScrollGesture.location(in: self)) else { return false }
        let velocity = tagScrollGesture.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) * 1.2
    }

    @objc func handleTagPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            tagScrollStart = face.tagScroll.offset
        case .changed:
            face.scrollTags(to: tagScrollStart - gesture.translation(in: self).x)
        default:
            break
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyAppearance()
    }

    private func applyAppearance() {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : (window?.screen.scale ?? 3)
        face.setAppearance(isDark: traitCollection.userInterfaceStyle == .dark, scale: scale)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bodyView.frame = bounds
        face.layout(in: bounds)
    }
}
#endif
