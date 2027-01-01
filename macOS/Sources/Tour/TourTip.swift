import RiverDesign
import SwiftUI

struct TourTip<Action: View>: View {
    private let words: String
    private let action: Action

    init(_ words: String, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.words = words
        self.action = action()
    }

    private var hasAction: Bool { Action.self != EmptyView.self }

    var body: some View {
        HStack(spacing: 18) {
            Text(words)
                .font(.system(size: 15, weight: .medium))
                .kerning(-0.1)
                .lineSpacing(2)
                .foregroundStyle(Palette.raised)
                .fixedSize(horizontal: false, vertical: true)
            action
        }
        .padding(.leading, 16)
        .padding(.trailing, hasAction ? 10 : 16)
        .padding(.vertical, hasAction ? 10 : 12)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.ink)
                .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        }
        .contentShape(.rect)
    }
}

struct TipButtonStyle: ButtonStyle {
    var isQuiet = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isQuiet ? Palette.raised.opacity(0.6) : Palette.ink)
            .padding(.horizontal, isQuiet ? 6 : 14)
            .frame(height: 32)
            .fixedSize()
            .background(Palette.raised.opacity(isQuiet ? 0 : 1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
    }
}

struct TipSpot<Tip: View>: View {
    let target: CGRect?
    let edges: [Edge]
    let rest: UnitPoint
    @ViewBuilder let tip: Tip

    var body: some View {
        TipPlacement(target: target, edges: edges, rest: rest) {
            tip
            if target != nil {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Palette.ink)
                    .frame(width: TipPlacement.pointer, height: TipPlacement.pointer)
                    .rotationEffect(.degrees(45))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct TipPlacement: Layout {
    let target: CGRect?
    let edges: [Edge]
    let rest: UnitPoint

    static let pointer: CGFloat = 13
    private static let gap: CGFloat = 13
    private static let corner: CGFloat = 24
    private static let margin: CGFloat = 16
    private static let widest = ProposedViewSize(width: 400, height: nil)

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tip = subviews.first else { return }
        let size = tip.sizeThatFits(Self.widest)
        let spot = Self.origin(of: size, in: bounds.size, target: target, edges: edges, rest: rest)
        tip.place(at: CGPoint(x: bounds.minX + spot.x, y: bounds.minY + spot.y), proposal: ProposedViewSize(size))
        guard let target, let pointer = subviews.dropFirst().first else { return }
        let point = Self.point(from: CGRect(origin: spot, size: size), to: target)
        pointer.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .center, proposal: .unspecified)
    }

    static func point(from tip: CGRect, to target: CGRect) -> CGPoint {
        let x = along(target.midX, from: tip.minX, to: tip.maxX)
        let y = along(target.midY, from: tip.minY, to: tip.maxY)
        if tip.maxY <= target.minY { return CGPoint(x: x, y: tip.maxY) }
        if tip.minY >= target.maxY { return CGPoint(x: x, y: tip.minY) }
        return CGPoint(x: tip.midX < target.midX ? tip.maxX : tip.minX, y: y)
    }

    private static func along(_ middle: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        guard end - start > corner * 2 else { return (start + end) / 2 }
        return max(min(middle, end - corner), start + corner)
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
