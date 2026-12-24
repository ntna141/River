import CoreGraphics
import Foundation

public enum PaneID: Hashable, Sendable {
    case home
    case side(UUID)
}

public enum PaneEdge: String, CaseIterable, Sendable {
    case leading, trailing
}

public struct Pane<Side: Identifiable>: Identifiable {
    public let id: PaneID
    public let side: Side?
    public internal(set) var focusCount = 0
    var width: CGFloat?
    var shownWidth: CGFloat = 0

    public var isHome: Bool {
        id == .home
    }

    static var home: Pane {
        Pane(id: .home, side: nil)
    }

    static func side(_ side: Side, width: CGFloat? = nil) -> Pane {
        Pane(id: .side(UUID()), side: side, width: width)
    }
}

struct PaneState<Side: Identifiable> {
    let sideLimit: Int
    private(set) var panes: [Pane<Side>] = [.home]
    private(set) var keyPane = PaneID.home
    private(set) var drag = PaneDrag.Phase.idle
    private(set) var homeWidth: CGFloat = 0
    private var settleCount = 0

    init(sideLimit: Int) {
        self.sideLimit = sideLimit
    }

    var isSplit: Bool {
        panes.count > 1
    }

    var hasHome: Bool {
        panes.contains { $0.isHome }
    }

    var isHomeKey: Bool {
        hasHome && (!isSplit || keyPane == .home)
    }

    var shownPanes: [Pane<Side>] {
        guard let order = drag.order else { return panes }
        let byID = Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0) })
        let ordered = order.compactMap { byID[$0] }
        return ordered.count == panes.count ? ordered : panes
    }

    func isKey(_ id: PaneID) -> Bool {
        !isSplit || keyPane == id
    }

    func contains(_ side: Side.ID) -> Bool {
        panes.contains { $0.side?.id == side }
    }

    func maxWidth(of id: PaneID) -> CGFloat {
        guard let place = panes.firstIndex(where: { $0.id == id }), place > 0 else { return PaneWidths.least }
        return panes[place].shownWidth + panes[place - 1].shownWidth - PaneWidths.least
    }

    func entryEdge(at index: Int) -> PaneEdge {
        let shown = shownPanes
        guard shown.count > 1, let home = shown.firstIndex(where: \.isHome) else {
            return shown[index].isHome ? .leading : .trailing
        }
        if index == home {
            return home == shown.count - 1 ? .trailing : .leading
        }
        return index < home ? .leading : .trailing
    }

    mutating func focus(_ id: PaneID) -> Bool {
        guard keyPane != id, panes.contains(where: { $0.id == id }) else { return false }
        keyPane = id
        return true
    }

    mutating func focus(side: Side.ID) -> Bool {
        guard let shown = panes.firstIndex(where: { $0.side?.id == side }) else { return false }
        panes[shown].focusCount += 1
        keyPane = panes[shown].id
        return true
    }

    mutating func place(_ side: Side, homeEdge: PaneEdge = .leading) {
        if focus(side: side.id) {
            return
        }
        let sides = panes.indices.filter { !panes[$0].isHome }
        if sides.count >= sideLimit, let last = sides.last {
            panes.remove(at: sides.last { panes[$0].id != keyPane } ?? last)
        }
        let pane = Pane.side(side)
        let isBeforeHome = panes.last?.isHome == true && (panes.count > 1 || homeEdge == .trailing)
        panes.insert(pane, at: isBeforeHome ? panes.count - 1 : panes.count)
        keyPane = pane.id
    }

    mutating func close(_ id: PaneID) -> Bool {
        guard isSplit else { return false }
        stopDragging()
        panes.removeAll { $0.id == id }
        normalize()
        return true
    }

    mutating func closeSides() {
        stopDragging()
        panes = [.home]
        keyPane = .home
    }

    mutating func moveHome(to edge: PaneEdge) -> Bool {
        guard isSplit, let origin = panes.firstIndex(where: \.isHome) else { return false }
        let place = edge == .leading ? 0 : panes.count - 1
        guard place != origin else { return false }
        stopDragging()
        move(from: origin, to: place, widths: panes.map(\.shownWidth))
        return true
    }

    mutating func showHome(replacingOnlySide: Bool, homeEdge: PaneEdge = .leading) {
        if hasHome {
            keyPane = .home
            return
        }
        stopDragging()
        if replacingOnlySide && panes.count == 1 {
            panes = [.home]
            keyPane = .home
            return
        }
        for index in panes.indices {
            panes[index].width = nil
        }
        panes.insert(.home, at: homeEdge == .leading ? 0 : panes.count)
        keyPane = .home
    }

    mutating func remove(_ sides: Set<Side.ID>) -> Bool {
        guard panes.contains(where: { $0.side.map { sides.contains($0.id) } ?? false }) else { return false }
        stopDragging()
        panes.removeAll { $0.side.map { sides.contains($0.id) } ?? false }
        normalize()
        return true
    }

    mutating func resize(_ id: PaneID, to width: CGFloat?) {
        guard let place = panes.firstIndex(where: { $0.id == id }), place > 0 else { return }
        guard let width else {
            for index in panes.indices {
                panes[index].width = nil
            }
            return
        }
        let change = width - panes[place].shownWidth
        panes[0].width = nil
        for other in panes.indices where other > 0 && other != place {
            panes[other].width = panes[other].shownWidth - (other == place - 1 ? change : 0)
        }
        panes[place].width = width
    }

    mutating func measure(_ id: PaneID, _ width: CGFloat) -> Bool {
        guard let place = panes.firstIndex(where: { $0.id == id }), panes[place].shownWidth != width else { return false }
        panes[place].shownWidth = width
        if id == .home {
            homeWidth = width
        }
        return true
    }

    mutating func restore(_ restored: [Pane<Side>]) -> Bool {
        guard panes.count == 1, hasHome, restored.count > 1 else { return false }
        panes = restored
        panes[0].width = nil
        normalize()
        return true
    }

    mutating func beginDrag(_ id: PaneID, translation: CGFloat) -> PaneDrag.Move? {
        guard case .idle = drag, var begun = PaneDrag(id: id, order: panes.map(\.id), widths: panes.map(\.shownWidth)) else { return nil }
        let move = begun.move(to: translation)
        drag = .dragging(begun)
        return move
    }

    mutating func moveDrag(_ id: PaneID, translation: CGFloat) -> PaneDrag.Move? {
        guard case .dragging(var current) = drag, current.id == id else { return nil }
        let move = current.move(to: translation)
        drag = .dragging(current)
        return move
    }

    mutating func endDrag(_ id: PaneID) -> Int? {
        guard case .dragging(let current) = drag, current.id == id else { return nil }
        return settle(current)
    }

    mutating func returnDrag() -> Int? {
        guard case .dragging(var current) = drag else { return nil }
        current.place = current.origin
        return settle(current)
    }

    mutating func finishSettling(_ count: Int) -> Bool {
        guard case .settling(let settled) = drag, count == settleCount else { return false }
        drag = .idle
        if settled.place != settled.origin {
            commit(settled)
        }
        return true
    }

    mutating func cancelDrag() -> Bool {
        guard case .dragging = drag else { return false }
        drag = .idle
        return true
    }

    @discardableResult
    mutating func stopDragging() -> Bool {
        if case .idle = drag { return false }
        drag = .idle
        settleCount += 1
        return true
    }

    mutating func stopDraggingIfPanesChanged() -> Bool {
        guard let order = drag.order, Set(order) != Set(panes.map(\.id)) else { return false }
        return stopDragging()
    }

    private mutating func settle(_ current: PaneDrag) -> Int {
        settleCount += 1
        drag = .settling(current)
        return settleCount
    }

    private mutating func commit(_ settled: PaneDrag) {
        guard panes.indices.contains(settled.origin), panes.indices.contains(settled.place) else { return }
        move(from: settled.origin, to: settled.place, widths: settled.widths)
    }

    private mutating func move(from origin: Int, to place: Int, widths: [CGFloat]) {
        let hasCustomWidth = panes.contains { $0.width != nil }
        var widths = widths
        panes.insert(panes.remove(at: origin), at: place)
        widths.insert(widths.remove(at: origin), at: place)
        for index in panes.indices {
            panes[index].width = hasCustomWidth && index > 0 ? widths[index] : nil
        }
    }

    private mutating func normalize() {
        if panes.isEmpty {
            panes = [.home]
        }
        if panes.count == 1 {
            panes[0].width = nil
        }
        if !panes.contains(where: { $0.id == keyPane }) {
            keyPane = panes[0].id
        }
    }
}
