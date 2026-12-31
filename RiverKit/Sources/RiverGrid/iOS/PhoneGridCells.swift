#if os(iOS)
import RiverDesign
import UIKit

@MainActor
final class PhoneCardCell: UICollectionViewCell, UIGestureRecognizerDelegate {
    static let reuseIdentifier = "PhoneCardCell"
    private static let revealWidth: CGFloat = 86
    private static let actionGap: CGFloat = 8

    let cardView = PhoneCardView()
    let deleteButton = UIButton(type: .system)
    let swipePan = UIPanGestureRecognizer()

    var lastTouchPoint: CGPoint = .zero
    private var allowsSwipeDelete = false
    private var swipeOffset: CGFloat = 0
    private var panStartOffset: CGFloat = 0
    private var crossedFullSwipe = false
    private var spokenActions: () -> [UIAccessibilityCustomAction] = { [] }
    private var isPicked = false
    private var onDelete: () -> Void = {}
    private var onSwipeOpened: (PhoneCardCell) -> Void = { _ in }
    private var onSwipeClosed: (PhoneCardCell) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = UIColor(Palette.danger)
        config.baseForegroundColor = .white
        config.image = UIImage(systemName: "trash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.title = "Delete"
        config.imagePlacement = .top
        config.imagePadding = 5
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        config.cornerStyle = .fixed
        config.background.cornerRadius = CardStyle.corner
        deleteButton.configuration = config
        deleteButton.layer.cornerCurve = .continuous
        deleteButton.clipsToBounds = true
        deleteButton.isHidden = true
        deleteButton.addTarget(self, action: #selector(handleDeleteTap), for: .touchUpInside)
        contentView.addSubview(deleteButton)

        contentView.addSubview(cardView)

        swipePan.addTarget(self, action: #selector(handleSwipePan(_:)))
        swipePan.delegate = self
        contentView.addGestureRecognizer(swipePan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cardView.bounds = contentView.bounds
        cardView.center = CGPoint(x: contentView.bounds.midX + swipeOffset, y: contentView.bounds.midY)
        layoutDeleteButton()
    }

    override var isAccessibilityElement: Bool {
        get { swipeOffset == 0 }
        set {}
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { isPicked ? [.button, .selected] : .button }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { spokenActions() }
        set {}
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        allowsSwipeDelete = false
        setSwipeOffset(0, animated: false)
        cardView.prepareForReuse()
    }

    func willDisplay() {
        cardView.willDisplay()
    }

    func didEndDisplaying() {
        setSwipeOffset(0, animated: false)
        cardView.didEndDisplaying()
    }

    func configure(
        entry: GridCard,
        style: CardStyle,
        pictures: CardPictures,
        query: String,
        activeTag: String?,
        isSelected: Bool,
        hasSelection: Bool,
        allowsSwipeDelete: Bool,
        spokenActions: @escaping () -> [UIAccessibilityCustomAction],
        delete: @escaping () -> Void,
        onSwipeOpened: @escaping (PhoneCardCell) -> Void,
        onSwipeClosed: @escaping (PhoneCardCell) -> Void
    ) {
        self.allowsSwipeDelete = allowsSwipeDelete
        self.spokenActions = spokenActions
        isPicked = isSelected
        accessibilityLabel = entry.spokenName
        onDelete = delete
        self.onSwipeOpened = onSwipeOpened
        self.onSwipeClosed = onSwipeClosed
        if !allowsSwipeDelete && swipeOffset != 0 {
            setSwipeOffset(0, animated: true)
        }
        cardView.configure(
            entry: entry,
            style: style,
            pictures: pictures,
            query: query,
            activeTag: activeTag,
            isSelected: isSelected,
            hasSelection: hasSelection
        )
    }

    func closeSwipe(animated: Bool) {
        guard swipeOffset != 0 else { return }
        setSwipeOffset(0, animated: animated)
        onSwipeClosed(self)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            lastTouchPoint = touch.location(in: cardView)
        }
        super.touchesBegan(touches, with: event)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipePan else { return true }
        guard allowsSwipeDelete else { return false }
        let point = swipePan.location(in: cardView)
        if swipeOffset == 0 && cardView.canHandleHorizontalTagPan(at: point) {
            return false
        }
        let velocity = swipePan.velocity(in: contentView)
        guard abs(velocity.x) > abs(velocity.y) * 1.4 else { return false }
        return velocity.x < 0 || swipeOffset < -0.5
    }

    @objc func handleSwipePan(_ gesture: UIPanGestureRecognizer) {
        let width = contentView.bounds.width
        let fullSwipeThreshold = max(160, width * 0.52)
        switch gesture.state {
        case .began:
            panStartOffset = swipeOffset
            crossedFullSwipe = -swipeOffset >= fullSwipeThreshold
            cardView.setPressed(false, animated: false)
        case .changed:
            let dx = gesture.translation(in: contentView).x
            let raw = panStartOffset + dx
            let clamped = min(0, max(-width, raw))
            setSwipeOffset(clamped, animated: false)
            let isOver = -clamped >= fullSwipeThreshold
            if isOver != crossedFullSwipe {
                crossedFullSwipe = isOver
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        case .ended, .cancelled:
            let vx = gesture.velocity(in: contentView).x
            let shouldFullDelete = gesture.state == .ended
                && (-swipeOffset >= fullSwipeThreshold || (vx < -900 && -swipeOffset > 80))
            if shouldFullDelete {
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
                    self.setSwipeOffset(-width - 16, animated: false)
                } completion: { _ in
                    self.onDelete()
                }
            } else if gesture.state == .ended && (-swipeOffset >= Self.revealWidth * 0.5 || vx < -400) {
                setSwipeOffset(-Self.revealWidth, animated: true)
                onSwipeOpened(self)
            } else {
                setSwipeOffset(0, animated: true)
                onSwipeClosed(self)
            }
        default:
            break
        }
    }

    @objc private func handleDeleteTap() {
        onDelete()
    }

    private func setSwipeOffset(_ offset: CGFloat, animated: Bool) {
        swipeOffset = offset
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.cardView.center = CGPoint(x: self.contentView.bounds.midX + offset, y: self.contentView.bounds.midY)
                self.layoutDeleteButton()
            }
        } else {
            cardView.center = CGPoint(x: contentView.bounds.midX + offset, y: contentView.bounds.midY)
            layoutDeleteButton()
        }
    }

    private func layoutDeleteButton() {
        let revealed = max(0, -swipeOffset - Self.actionGap)
        deleteButton.isHidden = revealed <= 1
        guard !deleteButton.isHidden else { return }
        deleteButton.frame = CGRect(
            x: contentView.bounds.width - revealed,
            y: 0,
            width: revealed,
            height: contentView.bounds.height
        )
    }
}

@MainActor
final class NoMatchesCell: UICollectionViewCell {
    static let reuseIdentifier = "NoMatchesCell"

    private let box = UIView()
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        box.layer.cornerRadius = CardStyle.corner
        box.layer.cornerCurve = .continuous
        box.layer.borderWidth = 1
        contentView.addSubview(box)

        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.numberOfLines = 2
        box.addSubview(label)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func configure(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        label.text = "No exact matches for \"\(trimmed)\""
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        box.frame = contentView.bounds
        label.frame = box.bounds.insetBy(dx: 16, dy: 12)
    }

    private func applyAppearance() {
        box.backgroundColor = Palette.cardColor.resolvedColor(with: traitCollection)
        box.layer.borderColor = Palette.lineColor.resolvedColor(with: traitCollection).cgColor
        label.textColor = Palette.grayColor.resolvedColor(with: traitCollection)
    }
}

@MainActor
final class SimilarHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SimilarHeaderCell"

    private let titleLabel = UILabel()
    let detailLabel = UILabel()
    let spinner = UIActivityIndicatorView(style: .medium)
    let toggleButton = UIButton(type: .system)
    private var onToggle: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        titleLabel.text = "Similar"
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        contentView.addSubview(titleLabel)

        contentView.addSubview(detailLabel)

        spinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)

        toggleButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        toggleButton.contentHorizontalAlignment = .trailing
        toggleButton.addTarget(self, action: #selector(handleToggle), for: .touchUpInside)
        contentView.addSubview(toggleButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func configure(count: Int, isLoading: Bool, extra: Int, isExpanded: Bool, toggle: @escaping () -> Void) {
        onToggle = toggle
        if isLoading {
            detailLabel.isHidden = true
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
            detailLabel.isHidden = false
            if count == 0 {
                detailLabel.font = .systemFont(ofSize: 13)
                detailLabel.textColor = Palette.grayColor.resolvedColor(with: traitCollection).withAlphaComponent(0.65)
                detailLabel.text = "None"
            } else {
                detailLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                detailLabel.textColor = Palette.grayColor.resolvedColor(with: traitCollection).withAlphaComponent(0.75)
                detailLabel.text = "\(count)"
            }
        }
        toggleButton.isHidden = extra <= 0
        if extra > 0 {
            toggleButton.setTitle(isExpanded ? "Show less" : "Show \(extra) more", for: .normal)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let topPad: CGFloat = 10
        let bottomPad: CGFloat = 2
        let midY = topPad + (contentView.bounds.height - topPad - bottomPad) / 2

        let titleSize = titleLabel.sizeThatFits(CGSize(width: width, height: 24))
        titleLabel.frame = CGRect(x: 0, y: midY - titleSize.height / 2, width: titleSize.width, height: titleSize.height)

        let detailX = titleLabel.frame.maxX + 8
        if !spinner.isHidden {
            let sSize = spinner.bounds.size
            spinner.center = CGPoint(x: detailX + sSize.width / 2, y: midY)
        }
        if !detailLabel.isHidden {
            let dSize = detailLabel.sizeThatFits(CGSize(width: width - detailX, height: 24))
            detailLabel.frame = CGRect(x: detailX, y: midY - dSize.height / 2, width: dSize.width, height: dSize.height)
        }

        if !toggleButton.isHidden {
            let bSize = toggleButton.sizeThatFits(CGSize(width: width, height: 28))
            toggleButton.frame = CGRect(x: width - bSize.width, y: midY - bSize.height / 2, width: bSize.width, height: bSize.height)
        }
    }

    @objc private func handleToggle() {
        onToggle()
    }

    private func applyAppearance() {
        titleLabel.textColor = Palette.grayColor.resolvedColor(with: traitCollection)
        toggleButton.setTitleColor(Palette.inkColor.resolvedColor(with: traitCollection), for: .normal)
    }
}
#endif
