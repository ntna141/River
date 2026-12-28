import RiverDesign
import SwiftUI

struct TourTip<Footer: View>: View {
    let title: String
    let footer: Footer

    private static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    init(_ title: String, @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.title = title
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(Palette.ink)
                .fixedSize()
            if Footer.self != EmptyView.self {
                HStack(spacing: 8) { footer }
                    .frame(minWidth: 200, alignment: .leading)
                    .padding(.top, 14)
            }
        }
        .padding(16)
        .background(Palette.raised)
        .clipShape(Self.shape)
        .surface(Self.shape, radius: 24, y: 10)
        .contentShape(.rect)
    }
}

struct TourRing: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        shape
            .stroke(CatchVisual.red, lineWidth: 2.5)
            .background {
                shape
                    .stroke(CatchVisual.red.opacity(0.35), lineWidth: 8)
                    .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.1]) { view, opacity in
                        view.opacity(opacity)
                    } animation: { _ in .easeInOut(duration: 0.8) }
            }
            .accessibilityHidden(true)
    }
}

struct TipPlacement: Layout {
    let target: CGRect?
    let edges: [Edge]
    let rest: UnitPoint

    private static let gap: CGFloat = 18
    private static let margin: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for tip in subviews {
            let size = tip.sizeThatFits(.unspecified)
            let spot = Self.origin(of: size, in: bounds.size, target: target, edges: edges, rest: rest)
            tip.place(at: CGPoint(x: bounds.minX + spot.x, y: bounds.minY + spot.y), proposal: ProposedViewSize(size))
        }
    }

    static func origin(of size: CGSize, in space: CGSize, target: CGRect?, edges: [Edge], rest: UnitPoint) -> CGPoint {
        let room = CGRect(origin: .zero, size: space).insetBy(dx: margin, dy: margin)
        guard let target else {
            return kept(
                CGPoint(x: room.minX + (room.width - size.width) * rest.x, y: room.minY + (room.height - size.height) * rest.y),
                size: size, in: room
            )
        }
        let spots = edges.map { kept(spot(on: $0, of: target, size: size), size: size, in: room) }
        let clear = spots.first { !CGRect(origin: $0, size: size).intersects(target) }
        return clear ?? spots.first ?? room.origin
    }

    private static func spot(on edge: Edge, of target: CGRect, size: CGSize) -> CGPoint {
        switch edge {
        case .trailing: CGPoint(x: target.maxX + gap, y: target.midY - size.height / 2)
        case .leading: CGPoint(x: target.minX - gap - size.width, y: target.midY - size.height / 2)
        case .bottom: CGPoint(x: target.midX - size.width / 2, y: target.maxY + gap)
        case .top: CGPoint(x: target.midX - size.width / 2, y: target.minY - gap - size.height)
        }
    }

    private static func kept(_ spot: CGPoint, size: CGSize, in room: CGRect) -> CGPoint {
        CGPoint(
            x: max(min(spot.x, room.maxX - size.width), room.minX),
            y: max(min(spot.y, room.maxY - size.height), room.minY)
        )
    }
}
