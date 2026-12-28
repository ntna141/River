#if os(macOS)
import Accelerate
import AppKit
import RiverImages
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
            appID: origin == nil ? nil : (seed.isMultiple(of: 2) ? "app.ready" : "app.slow"), hasLink: shape > 7,
            isSnippet: Bool.random(using: &dice), isPinned: isPinned
        )
    }

    static func cards(_ range: Range<Int>, prefix: String = "card", pins: Int = 0) -> [GridCard] {
        range.map { card("\(prefix)-\($0)", seed: $0, isPinned: $0 < pins) }
    }

    static func image(_ name: String, tall: Bool) -> CGImage {
        let shade = CGFloat(name.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) % 251 } * 97 % 251) / 251
        let size = tall ? CGSize(width: 150, height: 300) : CGSize(width: 300, height: 200)
        return draw(size) { context in
            context.setFillColor(CGColor(srgbRed: shade, green: 0.4, blue: 1 - shade, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 10, y: size.height - 30, width: 50, height: 20))
        }
    }

    static let icon = draw(CGSize(width: 28, height: 28)) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 0.2, blue: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: 28, height: 20))
    }

    private static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage {
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        body(context)
        return context.makeImage()!
    }
}

@MainActor final class GridStage {
    enum Expected: Equatable {
        case create, noMatches, header, more
        case card(GridCard)
    }

    @MainActor private final class Relay {
        var fetched: Set<String> = []
        var icons: Set<String> = ["app.ready"]

        func fetch(_ name: String) {
            fetched.insert(name)
        }
    }

    private final class Backdrop: NSView {
        override var isFlipped: Bool { true }
    }

    let window: NSWindow
    let presentation: GridPresentation
    let controller: GridController
    let pictures: CardPictures
    var content = GridContent()
    var calls: [String] = []
    var places: [CGRect] = []
    var fetched: Set<String> { relay.fetched }
    private let relay: Relay
    private let backdrop = Backdrop()

    init(_ presentation: GridPresentation = .grid, size: NSSize = NSSize(width: 1100, height: 780)) {
        _ = NSApplication.shared
        ImageCache.clear()
        self.presentation = presentation
        let relay = Relay()
        self.relay = relay
        pictures = CardPictures(
            fetchImage: { name, maxSide in
                await relay.fetch(name)
                return Sample.image(name, tall: maxSide == 900)
            },
            cachedIcon: { relay.icons.contains($0) ? Sample.icon : nil },
            loadIcon: { appID in
                try? await Task.sleep(for: .milliseconds(2))
                relay.icons.insert(appID)
                return Sample.icon
            }
        )
        controller = GridController(presentation: presentation, pictures: pictures)
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .aqua)
        backdrop.wantsLayer = true
        backdrop.frame = NSRect(x: 0, y: -4000, width: 2000, height: 2000)
        window.contentView!.wantsLayer = true
        window.contentView!.addSubview(backdrop)
        window.contentView!.addSubview(controller.view)
        controller.view.frame = window.contentView!.bounds
        controller.view.autoresizingMask = [.width, .height]
        record()
        window.orderFrontRegardless()
    }

    func close() {
        controller.viewWillDisappear()
        window.close()
    }

    var scroll: NSScrollView { controller.view as! NSScrollView }
    var list: NSCollectionView { scroll.documentView as! NSCollectionView }

    private func record() {
        var actions = GridActions()
        actions.open = { [weak self] in self?.calls.append("open \($0)") }
        actions.openBeside = { [weak self] in self?.calls.append("beside \($0)") }
        actions.toggleSelect = { [weak self] in self?.calls.append("select \($0)") }
        actions.clearSelection = { [weak self] in self?.calls.append("clear") }
        actions.pick = { [weak self] in self?.calls.append("pick \($0)") }
        actions.pin = { [weak self] in self?.calls.append("pin \($0)") }
        actions.move = { [weak self] in self?.calls.append("move \($0) after \($1 ?? "nothing") before \($2 ?? "nothing")") }
        actions.dragging = { [weak self] in self?.calls.append("dragging \($0)") }
        actions.delete = { [weak self] in self?.calls.append("delete \($0)") }
        actions.deleteSelected = { [weak self] in self?.calls.append("delete \($0.sorted())") }
        actions.toggleTag = { [weak self] in self?.calls.append("tag \($0.sorted()) \($1) \($2)") }
        actions.newTag = { [weak self] in
            self?.calls.append("new tag \($0.sorted())")
            self?.places.append($1)
        }
        actions.copyText = { [weak self] in self?.calls.append("text \($0)") }
        actions.copyImage = { [weak self] in self?.calls.append("image \($0)") }
        actions.copyLink = { [weak self] in self?.calls.append("link \($0)") }
        actions.loadMore = { [weak self] in self?.calls.append("load more") }
        controller.actions = actions
    }

    func show() {
        controller.update(content)
        controller.view.layoutSubtreeIfNeeded()
    }

    func scroll(to offset: CGFloat) {
        let room = max(0, presentation.row == nil ? list.frame.height - scroll.contentView.bounds.height : list.frame.width - scroll.contentView.bounds.width)
        let place = min(max(offset, 0), room)
        scroll.contentView.scroll(to: presentation.row == nil ? NSPoint(x: 0, y: place) : NSPoint(x: place, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        list.layoutSubtreeIfNeeded()
    }

    private var shown: (entries: [GridCard], similar: [GridCard]) {
        var seen: Set<GridCard.ID> = []
        return (content.entries.filter { seen.insert($0.id).inserted }, content.similar.filter { seen.insert($0.id).inserted })
    }

    var expected: [Expected] {
        let shown = shown
        if presentation.row != nil {
            return shown.entries.map(Expected.card) + (content.moreTitle == nil ? [] : [.more])
        }
        let isSearching = !content.query.allSatisfy(\.isWhitespace)
        guard isSearching else { return (content.showsCreate ? [.create] : []) + shown.entries.map(Expected.card) }
        let matches = content.isMatchesExpanded ? shown.entries : Array(shown.entries.prefix(collapsedCount(shown.entries)))
        return (content.showsCreate ? [.create] : []) + (shown.entries.isEmpty && !content.showsCreate ? [.noMatches] : [])
            + matches.map(Expected.card) + [.header] + shown.similar.map(Expected.card)
    }

    private func collapsedCount(_ entries: [GridCard]) -> Int {
        let columns = presentation.columnCount(for: scroll.contentSize.width)
        let spans = entries.map(span)
        return (0...spans.count).last { GridPacking.bands(spans: Array(spans.prefix($0)), columns: columns).reduce(0) { $0 + $1.rows } <= 2 } ?? 0
    }

    private func span(_ card: GridCard) -> Int {
        card.hasPreview && card.isTall ? 2 : 1
    }

    var expectedFrames: [CGRect] {
        let expected = expected
        let width = scroll.contentSize.width
        let spans = expected.map { cell -> Int in
            switch cell {
            case .create, .more: 1
            case .noMatches: -1
            case .header: 0
            case .card(let card): presentation.row != nil ? 1 : span(card)
            }
        }
        return GridPlacement.place(
            presentation: presentation, spans: spans, headerAt: expected.firstIndex(of: .header),
            columns: presentation.columnCount(for: width), width: width
        ).frames
    }

    func problem(comparingPictures: Bool = true) -> String? {
        controller.view.layoutSubtreeIfNeeded()
        let expected = expected
        let frames = expectedFrames
        guard list.numberOfItems(inSection: 0) == expected.count else {
            return "\(list.numberOfItems(inSection: 0)) cells instead of \(expected.count)"
        }
        let visible = scroll.contentView.bounds
        for (index, frame) in frames.enumerated() where frame.insetBy(dx: 1, dy: 1).intersects(visible) {
            guard let item = list.item(at: IndexPath(item: index, section: 0)) else { return "cell \(index) is missing" }
            let view = item.view
            guard abs(view.frame.minX - frame.minX) < 1, abs(view.frame.minY - frame.minY) < 1,
                  abs(view.frame.width - frame.width) < 1, abs(view.frame.height - frame.height) < 1
            else { return "cell \(index) is at \(view.frame) instead of \(frame)" }
            let problem = switch expected[index] {
            case .create: (item as? NewNoteGridItem)?.hosting == nil ? "is not the new note card" : nil
            case .noMatches: problem(noMatches: item)
            case .header: problem(header: item)
            case .more: problem(more: item)
            case .card(let card): problem(card: card, in: item, comparingPictures: comparingPictures)
            }
            if let problem { return "cell \(index) \(problem)" }
        }
        return nil
    }

    private func problem(noMatches item: NSCollectionViewItem) -> String? {
        guard let notice = (item as? NoMatchesGridItem)?.hosting?.rootView else { return "does not say that nothing matched" }
        let query = content.query.trimmingCharacters(in: .whitespaces)
        return notice.query == query ? nil : "says that \(notice.query) has no matches instead of \(query)"
    }

    private func problem(header item: NSCollectionViewItem) -> String? {
        guard let header = (item as? SimilarHeaderGridItem)?.hosting?.rootView else { return "is not the header" }
        guard header.isLoading == content.isSimilarLoading else {
            return header.isLoading ? "is a header that still loads" : "is a header that does not show loading"
        }
        let shown = shown
        guard header.count == shown.similar.count else { return "is a header that counts \(header.count) instead of \(shown.similar.count)" }
        let extra = shown.entries.count - collapsedCount(shown.entries)
        let title = extra <= 0 ? nil : content.isMatchesExpanded ? "Show less" : "Show \(extra) more"
        guard header.action?.title == title else { return "is a header that says \(header.action?.title ?? "nothing") instead of \(title ?? "nothing")" }
        return header.action.map { $0.expanded == content.isMatchesExpanded } ?? true ? nil : "is a header with the wrong arrow"
    }

    private func problem(more item: NSCollectionViewItem) -> String? {
        guard let more = (item as? MoreGridItem)?.hosting?.rootView else { return "does not offer more" }
        return more.title == content.moreTitle ? nil : "says \(more.title) instead of \(content.moreTitle ?? "nothing")"
    }

    private func problem(card: GridCard, in item: NSCollectionViewItem, comparingPictures: Bool) -> String? {
        guard let shown = item.view as? GridCardView else { return "is not a card" }
        guard comparingPictures else { return nil }
        let fresh = fresh(card, size: shown.frame.size)
        if card.hasPreview, ImageCache.image(for: card.image!, maxSide: card.isTall ? 900 : 600) == nil {
            return "has not loaded the picture of \(card.id)"
        }
        return looksAlike(shown, fresh) ? nil : "does not look like \(card.id)"
    }

    struct Unsettled: Error {
        let problem: String
        let history: [String]
    }

    func settle(comparingPictures: Bool = true, after history: [String] = []) async throws {
        var last: String?
        for _ in 0..<60 {
            last = problem(comparingPictures: comparingPictures)
            guard last != nil else { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        if let last { throw Unsettled(problem: last, history: history) }
    }

    private func fresh(_ card: GridCard, size: NSSize) -> GridCardView {
        backdrop.subviews.forEach { $0.removeFromSuperview() }
        let view = GridCardView()
        view.frame = NSRect(origin: .zero, size: size)
        backdrop.addSubview(view)
        let ready = pictures
        view.configure(
            entry: card, style: presentation.row != nil ? presentation.grid.card : presentation.grid(in: scroll.contentSize.width).card,
            pictures: CardPictures(fetchImage: ready.fetchImage, cachedIcon: { _ in Sample.icon }, loadIcon: ready.loadIcon),
            query: content.query, tag: content.tag, isLoading: content.loading.contains(card.id),
            isSelected: content.selected.contains(card.id), hasSelection: content.isSelecting || !content.selected.isEmpty,
            actions: GridCardView.Actions()
        )
        return view
    }

    private func looksAlike(_ one: NSView, _ other: NSView) -> Bool {
        guard let first = pixels(one), let second = pixels(other), first.count == second.count else { return false }
        var largest: Float = 0
        vDSP_maxmgv(vDSP.subtract(first, second), 1, &largest, vDSP_Length(first.count))
        return largest <= 8
    }

    private func pixels(_ view: NSView) -> [Float]? {
        view.window?.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        guard let layer = view.layer, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = context.data else { return nil }
        layer.render(in: context)
        let count = width * height * 4
        return vDSP.integerToFloatingPoint(
            UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: count), floatingPointType: Float.self
        )
    }

    var visibleCards: [GridCard.ID] {
        let expected = expected
        return list.indexPathsForVisibleItems().sorted().compactMap { path in
            guard path.item < expected.count, case .card(let card) = expected[path.item] else { return nil }
            return card.id
        }
    }

    func card(_ index: Int) -> GridCardView? {
        list.item(at: IndexPath(item: index, section: 0))?.view as? GridCardView
    }

    func event(_ type: NSEvent.EventType, at point: NSPoint, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    func click(_ view: GridCardView, at point: NSPoint, flags: NSEvent.ModifierFlags = []) {
        let place = view.convert(point, to: nil)
        view.mouseDown(with: event(.leftMouseDown, at: place, flags: flags))
        view.mouseUp(with: event(.leftMouseUp, at: place, flags: flags))
    }

    func tagMenu(of view: GridCardView) -> [String] {
        let menu = view.menu(for: event(.rightMouseDown, at: view.convert(NSPoint(x: 40, y: 40), to: nil)))
        return menu?.item(withTitle: "Tag")?.submenu?.items.map(\.title) ?? []
    }

    func choose(_ title: String, in view: GridCardView) -> Bool {
        func find(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == title { return item }
                if let found = item.submenu.flatMap(find) { return found }
            }
            return nil
        }
        guard let menu = view.menu(for: event(.rightMouseDown, at: view.convert(NSPoint(x: 40, y: 40), to: nil))),
              let item = find(menu), let action = item.action
        else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }
}
#endif
