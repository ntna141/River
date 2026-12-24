#if os(macOS)
import SwiftUI

public struct PaneStack<Side: Identifiable, Content: View>: View {
    private let control: PaneControl<Side>
    private let canReorder: Bool
    private let focus: (PaneID) -> Void
    private let content: (Pane<Side>, Int) -> Content

    public init(
        _ model: PaneModel<Side>, canReorder: Bool = true, focus: @escaping (PaneID) -> Void,
        @ViewBuilder content: @escaping (_ pane: Pane<Side>, _ index: Int) -> Content
    ) {
        control = model.control
        self.canReorder = canReorder
        self.focus = focus
        self.content = content
    }

    public var body: some View {
        let state = control.state
        SplitLayout {
            ForEach(Array(state.shownPanes.enumerated()), id: \.element.id) { index, pane in
                let isLifted = state.drag.liftedID == pane.id
                let page = content(pane, index)
                PaneMover(offset: state.drag.offset(at: index)) { travel in
                    slot(for: pane, at: index, in: state, travel: travel, page: page)
                }
                .transition(.move(edge: state.entryEdge(at: index) == .leading ? .leading : .trailing))
                .layoutValue(key: SplitWidth.self, value: pane.width)
                .zIndex(state.drag.raisedID == pane.id ? 1 : 0)
                .transaction { transaction in
                    if isLifted {
                        transaction.animation = nil
                    }
                }
            }
        }
        .onChange(of: state.panes.map(\.id)) { control.panesChanged() }
        .onDisappear { control.cancelDrag() }
    }

    private func slot(
        for pane: Pane<Side>, at index: Int, in state: PaneState<Side>, travel: Binding<CGFloat>, page: Content
    ) -> some View {
        PaneSlot(
            width: pane.shownWidth,
            limit: state.maxWidth(of: pane.id),
            state: slotState(of: pane, at: index, in: state),
            focus: { focus(pane.id) },
            resize: { width in control.state.resize(pane.id, to: width) },
            measure: { width in control.change { $0.measure(pane.id, width) } },
            onDragBegan: { translation in
                if canReorder {
                    control.beginDrag(pane.id, translation: translation, travel: travel)
                }
            },
            onDragChanged: { control.moveDrag(pane.id, translation: $0, travel: travel) },
            onDragEnded: { control.endDrag(pane.id) }
        ) {
            page
        }
    }

    private func slotState(of pane: Pane<Side>, at index: Int, in state: PaneState<Side>) -> PaneSlotState {
        guard state.isSplit else { return .solo }
        let drag: PaneSlotState.Drag = if state.drag.liftedID == pane.id {
            .lifted
        } else if state.drag.order != nil {
            .sibling
        } else {
            .idle
        }
        return .split(hasDivider: index > 0, drag: drag)
    }
}

private struct PaneMover<Slot: View>: View {
    let offset: CGFloat?
    let slot: (Binding<CGFloat>) -> Slot
    @State private var travel: CGFloat = 0

    var body: some View {
        slot($travel).modifier(PaneShift(offset: offset, travel: $travel))
    }
}

private struct PaneShift: ViewModifier {
    let offset: CGFloat?
    @Binding var travel: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: offset ?? travel)
    }
}

private struct SplitWidth: LayoutValueKey {
    static let defaultValue: CGFloat? = nil
}

private struct SplitLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let least = PaneWidths.least(for: subviews.count)
        let heights = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: PaneWidths.least, height: proposal.height)).height
        }
        return CGSize(width: max(proposal.width ?? least, least), height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, PaneWidths.share(bounds.width, wanted: subviews.map { $0[SplitWidth.self] })) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width
        }
    }
}
#endif
