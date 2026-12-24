import CoreGraphics

struct PaneDrag: Equatable {
    enum Phase: Equatable {
        case idle
        case dragging(PaneDrag)
        case settling(PaneDrag)

        var order: [PaneID]? {
            raised?.order
        }

        var liftedID: PaneID? {
            if case .dragging(let drag) = self { drag.id } else { nil }
        }

        var raisedID: PaneID? {
            raised?.id
        }

        func offset(at index: Int) -> CGFloat? {
            switch self {
            case .idle: 0
            case .dragging(let drag): index == drag.origin ? nil : drag.siblingOffset(at: index)
            case .settling(let drag): index == drag.origin ? drag.slots[drag.place] - drag.homeX : drag.siblingOffset(at: index)
            }
        }

        private var raised: PaneDrag? {
            switch self {
            case .idle: nil
            case .dragging(let drag), .settling(let drag): drag
            }
        }
    }

    struct Move: Equatable {
        let travel: CGFloat
        let changesPlace: Bool
    }

    let id: PaneID
    let origin: Int
    let order: [PaneID]
    let widths: [CGFloat]
    let homeX: CGFloat
    let slots: [CGFloat]
    var place: Int

    init?(id: PaneID, order: [PaneID], widths: [CGFloat]) {
        guard order.count > 1, order.count == widths.count, let origin = order.firstIndex(of: id), widths.allSatisfy({ $0 > 0 }) else { return nil }
        var others = widths
        others.remove(at: origin)
        self.id = id
        self.origin = origin
        self.order = order
        self.widths = widths
        homeX = widths[..<origin].reduce(0, +)
        slots = widths.indices.map { others[..<$0].reduce(0, +) }
        place = origin
    }

    mutating func move(to wanted: CGFloat) -> Move {
        let travel = min(max(wanted, -homeX), widths.reduce(0, +) - widths[origin] - homeX)
        let x = homeX + travel
        let nearest = slots.indices.min { abs(slots[$0] - x) < abs(slots[$1] - x) } ?? place
        defer { place = nearest }
        return Move(travel: travel, changesPlace: nearest != place)
    }

    private func siblingOffset(at index: Int) -> CGFloat {
        if origin < place, index > origin, index <= place {
            return -widths[origin]
        }
        if place < origin, index >= place, index < origin {
            return widths[origin]
        }
        return 0
    }
}
