import RiverImages
import UIKit
@testable import RiverGrid

struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum Sample {
    private static let words = [
        "river", "note", "design", "speech", "model", "budget", "garden", "مرحبا", "日本語", "quarterly", "review", "👩🏽‍💻", "a",
        "averylongwordthatdoesnotfitonasinglelineofacard",
    ]
    static let tags = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"]

    static func card(_ id: String, seed: Int, isPinned: Bool = false) -> GridCard {
        var dice = Dice(state: UInt64(seed) &* 7919 &+ 17)
        func text(_ count: Int) -> String {
            (0..<count).map { _ in words.randomElement(using: &dice)! }.joined(separator: " ")
        }
        let shape = Int.random(in: 0..<10, using: &dice)
        let topics = Array(tags.prefix(Int.random(in: 0...tags.count, using: &dice)))
        let origin = Bool.random(using: &dice) ? "Safari" : nil
        return GridCard(
            id: id, title: text(Int.random(in: 1...9, using: &dice)), excerpt: text(Int.random(in: 0...60, using: &dice)),
            image: shape < 4 ? "picture-\(seed)" : nil, isTall: shape == 0, tags: (origin.map { [$0] } ?? []) + topics, topics: topics,
            appID: nil, hasLink: shape > 7, isSnippet: Bool.random(using: &dice), isPinned: isPinned
        )
    }

    static func cards(_ range: Range<Int>, prefix: String = "card", pins: Int = 0) -> [GridCard] {
        range.map { card("\(prefix)-\($0)", seed: $0, isPinned: $0 < pins) }
    }

    static func note(_ id: String, tags: [String] = [], topics: [String]? = nil, image: String? = nil, hasLink: Bool = false, isPinned: Bool = false) -> GridCard {
        GridCard(
            id: id, title: "Title", excerpt: "Words", image: image, isTall: false, tags: tags, topics: topics ?? tags,
            appID: nil, hasLink: hasLink, isSnippet: false, isPinned: isPinned
        )
    }

    static func image(_ name: String, tall: Bool) -> CGImage {
        let shade = CGFloat(name.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) % 251 } * 97 % 251) / 251
        let size = tall ? CGSize(width: 150, height: 300) : CGSize(width: 300, height: 200)
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: shade, green: 0.4, blue: 1 - shade, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 10, y: size.height - 30, width: 50, height: 20))
        return context.makeImage()!
    }
}

final class StagedPan: UIPanGestureRecognizer {
    struct Finger {
        var state = UIGestureRecognizer.State.possible
        var place = CGPoint.zero
        var travel = CGPoint.zero
        var speed = CGPoint.zero
    }

    static var finger = Finger()

    override var state: UIGestureRecognizer.State {
        get { Self.finger.state }
        set {}
    }

    override func translation(in view: UIView?) -> CGPoint { Self.finger.travel }
    override func velocity(in view: UIView?) -> CGPoint { Self.finger.speed }
    override func location(in view: UIView?) -> CGPoint { view?.convert(Self.finger.place, from: nil) ?? Self.finger.place }
}

@MainActor final class PhoneGridStage {
    enum Expected: Equatable {
        case noMatches, header
        case card(GridCard)
    }

    struct Unsettled: Error {
        let problem: String
        let history: [String]
    }

    struct NoScene: Error {}

    let window: UIWindow
    let controller: PhoneGridController
    let pictures: CardPictures
    var content = PhoneGridContent()
    var calls: [String] = []
    private let backdrop = UIView(frame: CGRect(x: 0, y: -4000, width: 800, height: 2000))

    convenience init(delay: @escaping @Sendable (String) -> Duration = { _ in .zero }) throws {
        try self.init(pictures: CardPictures { name, maxSide in
            let delay = delay(name)
            if delay > .zero { await Task.detached { try? await Task.sleep(for: delay) }.value }
            return Sample.image(name, tall: maxSide == 900)
        })
    }

    init(pictures: CardPictures) throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { throw NoScene() }
        ImageCache.clear()
        PhoneGridController.releaseMemory()
        self.pictures = pictures
        controller = PhoneGridController(pictures: pictures)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.windowLevel = .normal + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = controller
        window.layer.speed = 20
        window.makeKeyAndVisible()
        controller.view.addSubview(backdrop)
        record()
        content.userTags = Sample.tags
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    var list: UICollectionView { controller.collectionView }
    var top: CGFloat { -list.adjustedContentInset.top }

    private func record() {
        var actions = PhoneGridActions()
        actions.open = { [weak self] in self?.calls.append("open \($0)") }
        actions.toggleSelect = { [weak self] in self?.calls.append("select \($0)") }
        actions.select = { [weak self] in
            self?.content.selected = $0
            self?.show()
        }
        actions.pick = { [weak self] in self?.calls.append("pick \($0)") }
        actions.pin = { [weak self] in self?.calls.append("pin \($0)") }
        actions.delete = { [weak self] in self?.calls.append("delete \($0)") }
        actions.toggleTag = { [weak self] in self?.calls.append("tag \($0.sorted().joined(separator: " ")) \($1) \($2)") }
        actions.newTag = { [weak self] in self?.calls.append("new tag \($0)") }
        actions.copyText = { [weak self] in self?.calls.append("text \($0)") }
        actions.copyImage = { [weak self] in self?.calls.append("image \($0)") }
        actions.copyLink = { [weak self] in self?.calls.append("link \($0)") }
        actions.loadMore = { [weak self] in self?.calls.append("load more") }
        actions.toggleMatches = { [weak self] in self?.calls.append("matches") }
        actions.headerHidden = { [weak self] in self?.calls.append("header hidden \($0)") }
        actions.pulled = { [weak self] in self?.calls.append("pulled \($0)") }
        actions.dragging = { [weak self] in self?.calls.append("dragging \($0)") }
        actions.scrolling = { [weak self] in self?.calls.append("scrolling \($0)") }
        actions.swiped = { [weak self] in self?.calls.append("swiped \($0.width) \($0.height)") }
        controller.actions = actions
    }

    func show() {
        controller.update(content)
        controller.view.layoutIfNeeded()
    }

    func scroll(to offset: CGFloat) {
        let room = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        list.contentOffset.y = min(max(offset + top, top), max(top, room))
        list.layoutIfNeeded()
    }

    private var shown: (entries: [GridCard], similar: [GridCard]) {
        var seen: Set<GridCard.ID> = []
        return (content.entries.filter { seen.insert($0.id).inserted }, content.similar.filter { seen.insert($0.id).inserted })
    }

    private func collapsedCount(_ entries: [GridCard]) -> Int {
        guard content.columns > 1 else { return min(3, entries.count) }
        let spans = entries.map { $0.isTall ? 2 : 1 }
        return (0...spans.count).last {
            GridPacking.bands(spans: Array(spans.prefix($0)), columns: content.columns).reduce(0) { $0 + $1.rows } <= 2
        } ?? 0
    }

    var expected: [Expected] {
        let shown = shown
        guard !content.query.allSatisfy(\.isWhitespace) else { return shown.entries.map(Expected.card) }
        let matches = content.isMatchesExpanded ? shown.entries : Array(shown.entries.prefix(collapsedCount(shown.entries)))
        return (shown.entries.isEmpty ? [.noMatches] : matches.map(Expected.card)) + [.header] + shown.similar.map(Expected.card)
    }

    var expectedFrames: [CGRect] {
        let width = list.bounds.width
        let slots = expected.map { cell -> PhoneGridPlacement.Slot in
            switch cell {
            case .noMatches: .full(height: PhoneGridPlacement.noMatchesHeight)
            case .header: .full(height: PhoneGridPlacement.similarHeaderHeight)
            case .card(let card) where content.columns > 1: .card(rows: card.isTall ? 2 : 1)
            case .card(let card):
                .full(height: CardText.height(
                    of: card, query: content.query, style: .phoneList, width: PhoneGridPlacement.inner(width), isDark: window.overrideUserInterfaceStyle == .dark
                ))
            }
        }
        return PhoneGridPlacement.place(slots, columns: content.columns, width: width, scale: list.traitCollection.displayScale).frames
    }

    func problem() -> String? {
        controller.view.layoutIfNeeded()
        let expected = expected
        guard list.numberOfItems(inSection: 0) == expected.count else {
            return "\(list.numberOfItems(inSection: 0)) cells instead of \(expected.count)"
        }
        for (index, frame) in expectedFrames.enumerated() where frame.insetBy(dx: 1, dy: 1).intersects(list.bounds) {
            guard let cell = list.cellForItem(at: IndexPath(item: index, section: 0)) else { return "cell \(index) is missing" }
            guard abs(cell.frame.minX - frame.minX) < 0.5, abs(cell.frame.minY - frame.minY) < 0.5,
                  abs(cell.frame.width - frame.width) < 0.5, abs(cell.frame.height - frame.height) < 0.5
            else { return "cell \(index) is at \(cell.frame) instead of \(frame)" }
            let problem = switch expected[index] {
            case .noMatches: problem(noMatches: cell)
            case .header: problem(header: cell)
            case .card(let card): problem(card: card, in: cell)
            }
            if let problem { return "cell \(index) \(problem)" }
        }
        return nil
    }

    private func problem(noMatches cell: UICollectionViewCell) -> String? {
        guard let cell = cell as? NoMatchesCell else { return "does not say that nothing matched" }
        let wanted = "No exact matches for \"\(content.query.trimmingCharacters(in: .whitespacesAndNewlines))\""
        return cell.label.text == wanted ? nil : "says \(cell.label.text ?? "nothing") instead of \(wanted)"
    }

    private func problem(header cell: UICollectionViewCell) -> String? {
        guard let header = cell as? SimilarHeaderCell else { return "is not the header" }
        guard header.spinner.isAnimating == content.isSimilarLoading, header.detailLabel.isHidden == content.isSimilarLoading else {
            return content.isSimilarLoading ? "is a header that does not show loading" : "is a header that still loads"
        }
        let shown = shown
        let count = shown.similar.isEmpty ? "None" : "\(shown.similar.count)"
        if !content.isSimilarLoading, header.detailLabel.text != count {
            return "is a header that counts \(header.detailLabel.text ?? "nothing") instead of \(count)"
        }
        let extra = shown.entries.count - collapsedCount(shown.entries)
        let title = extra <= 0 ? nil : content.isMatchesExpanded ? "Show less" : "Show \(extra) more"
        let button = header.toggleButton.isHidden ? nil : header.toggleButton.title(for: .normal)
        return button == title ? nil : "is a header that says \(button ?? "nothing") instead of \(title ?? "nothing")"
    }

    private func problem(card: GridCard, in cell: UICollectionViewCell) -> String? {
        guard let cell = cell as? PhoneCardCell else { return "is not a card" }
        if let image = card.image, ImageCache.image(for: image, maxSide: side(card)) == nil {
            return "has not loaded the picture of \(card.id)"
        }
        return looksAlike(cell.cardView, fresh(card, size: cell.frame.size)) ? nil : "does not look like \(card.id)"
    }

    func side(_ card: GridCard) -> Int {
        content.columns == 1 || card.isTall ? 900 : 600
    }

    func settle(after history: [String] = []) async throws {
        var last: String?
        for _ in 0..<300 {
            last = problem()
            guard last != nil else { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        if let last { throw Unsettled(problem: last, history: history) }
    }

    private func fresh(_ card: GridCard, size: CGSize) -> PhoneCardView {
        backdrop.subviews.forEach { $0.removeFromSuperview() }
        let view = PhoneCardView()
        view.frame = CGRect(origin: .zero, size: size)
        backdrop.addSubview(view)
        view.configure(
            entry: card, style: content.columns > 1 ? .phoneGrid : .phoneList, pictures: pictures, query: content.query, activeTag: content.tag,
            isSelected: content.selected.contains(card.id), hasSelection: !content.selected.isEmpty
        )
        return view
    }

    private func looksAlike(_ one: UIView, _ other: UIView) -> Bool {
        let first = pixels(one)
        let second = pixels(other)
        return first.count == second.count && zip(first, second).allSatisfy { abs(Int($0) - Int($1)) <= 8 }
    }

    private func pixels(_ view: UIView) -> [UInt8] {
        view.layoutIfNeeded()
        let edge = 8
        let width = Int(view.bounds.width) + edge * 2
        let height = Int(view.bounds.height) + edge * 2
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.translateBy(x: CGFloat(edge), y: CGFloat(edge))
            view.layer.render(in: context)
        }
        return bytes
    }

    func showsRed(_ index: Int) -> Bool {
        guard let cell = cell(index) else { return false }
        let bytes = pixels(cell.cardView)
        return stride(from: 0, to: bytes.count, by: 4).contains { bytes[$0] > 240 && bytes[$0 + 1] < 10 && bytes[$0 + 2] < 10 }
    }

    func cell(_ index: Int) -> PhoneCardCell? {
        list.cellForItem(at: IndexPath(item: index, section: 0)) as? PhoneCardCell
    }

    func tap(_ index: Int, at point: CGPoint) {
        guard let cell = cell(index) else { return }
        let path = IndexPath(item: index, section: 0)
        cell.lastTouchPoint = point
        controller.collectionView(list, didHighlightItemAt: path)
        controller.collectionView(list, didUnhighlightItemAt: path)
        controller.collectionView(list, didSelectItemAt: path)
    }

    func menu(for index: Int) -> UIMenu? {
        let path = IndexPath(item: index, section: 0)
        typealias Provider = @convention(block) ([UIMenuElement]) -> UIMenu?
        guard let configuration = controller.collectionView(list, contextMenuConfigurationForItemsAt: [path], point: .zero),
              let provider = configuration.value(forKey: "actionProvider")
        else { return nil }
        return unsafeBitCast(provider as AnyObject, to: Provider.self)([])
    }

    func menuAction(_ title: String, for index: Int) -> UIAction? {
        func find(_ menu: UIMenu) -> UIAction? {
            for child in menu.children {
                if let action = child as? UIAction, action.title == title { return action }
                if let found = (child as? UIMenu).flatMap(find) { return found }
            }
            return nil
        }
        return menu(for: index).flatMap(find)
    }

    func choose(_ title: String, for index: Int) -> Bool {
        guard let action = menuAction(title, for: index) else { return false }
        action.performWithSender(nil, target: nil)
        return true
    }

    func drag(
        _ recognizer: UIPanGestureRecognizer, from place: CGPoint, by travel: CGPoint, speed: CGPoint? = nil,
        end: UIGestureRecognizer.State = .ended, handle: (UIPanGestureRecognizer) -> Void
    ) -> Bool {
        if !(recognizer is StagedPan) {
            object_setClass(recognizer, StagedPan.self)
        }
        defer { StagedPan.finger = StagedPan.Finger() }
        StagedPan.finger = StagedPan.Finger(place: place, speed: speed ?? travel)
        guard recognizer.delegate?.gestureRecognizerShouldBegin?(recognizer) != false else { return false }
        for (state, travel) in [(UIGestureRecognizer.State.began, .zero), (.changed, travel), (end, travel)] {
            StagedPan.finger.state = state
            StagedPan.finger.travel = travel
            handle(recognizer)
        }
        return true
    }

    @discardableResult
    func swipe(_ index: Int, by distance: CGFloat, at y: CGFloat = 20, speed: CGFloat = -100, end: UIGestureRecognizer.State = .ended) -> Bool {
        guard let cell = cell(index) else { return false }
        let place = cell.cardView.convert(CGPoint(x: 60, y: y), to: nil)
        return drag(cell.swipePan, from: place, by: CGPoint(x: distance, y: 0), speed: CGPoint(x: speed, y: 0), end: end) { cell.handleSwipePan($0) }
    }

    func dragSelection(through places: [CGPoint], ending: UIGestureRecognizer.State? = .ended, along: (Int) -> Void = { _ in }) -> Bool {
        let pan = controller.selectPan
        if !(pan is StagedPan) {
            object_setClass(pan, StagedPan.self)
        }
        defer { StagedPan.finger = StagedPan.Finger() }
        StagedPan.finger = StagedPan.Finger(place: places[0], speed: CGPoint(x: 100, y: 0))
        guard controller.gestureRecognizerShouldBegin(pan) else { return false }
        StagedPan.finger.state = .began
        controller.handleSelectPan(pan)
        for (index, place) in places.enumerated().dropFirst() {
            StagedPan.finger.state = .changed
            StagedPan.finger.place = place
            StagedPan.finger.travel = CGPoint(x: place.x - places[0].x, y: place.y - places[0].y)
            controller.handleSelectPan(pan)
            along(index)
        }
        if let ending {
            StagedPan.finger.state = ending
            controller.handleSelectPan(pan)
        }
        return true
    }

    func center(_ index: Int) -> CGPoint {
        let frame = list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))!.frame
        return list.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
    }
}
