import CoreGraphics

public struct PaneLayout: Equatable, Sendable {
    struct Slot: Equatable, Sendable {
        let side: String?
        let width: CGFloat?
    }

    private static let homeToken = "library"

    let slots: [Slot]

    init(slots: [Slot]) {
        self.slots = slots
    }

    public init(tokens: [String], widths: [Double]) {
        slots = tokens.enumerated().map { place, token in
            let width = widths.indices.contains(place) ? widths[place] : 0
            return Slot(side: token == Self.homeToken ? nil : token, width: width > 0 ? CGFloat(width) : nil)
        }
    }

    public var tokens: [String] {
        kept.map { $0.side ?? Self.homeToken }
    }

    public var widths: [Double] {
        kept.map { Double($0.width ?? 0) }
    }

    private var kept: [Slot] {
        slots.count > 1 ? slots : []
    }
}

extension PaneState where Side.ID: RawRepresentable<String> {
    var layout: PaneLayout {
        PaneLayout(slots: panes.map { PaneLayout.Slot(side: $0.side?.id.rawValue, width: $0.width) })
    }

    func sides(in layout: PaneLayout) -> [Side.ID] {
        guard !isSplit, hasHome else { return [] }
        return layout.slots.prefix(sideLimit + 1).compactMap { $0.side.flatMap(Side.ID.init(rawValue:)) }
    }

    mutating func restore(_ layout: PaneLayout, homeEdge: PaneEdge = .leading, side: (Side.ID) -> Side?) -> Bool {
        var restored: [Pane<Side>] = []
        for slot in layout.slots.prefix(sideLimit + 1) {
            if let token = slot.side {
                guard restored.filter({ !$0.isHome }).count < sideLimit,
                      let found = Side.ID(rawValue: token).flatMap(side) else { continue }
                restored.append(.side(found, width: slot.width))
            } else if !restored.contains(where: \.isHome) {
                var home = Pane<Side>.home
                home.width = slot.width
                restored.append(home)
            }
        }
        if restored.count == 1, !restored[0].isHome {
            restored.insert(.home, at: homeEdge == .leading ? 0 : 1)
        }
        return restore(restored)
    }
}
