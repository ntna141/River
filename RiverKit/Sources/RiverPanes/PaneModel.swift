#if os(macOS)
import AppKit
import SwiftUI

@MainActor
public struct PaneModel<Side: Identifiable>: DynamicProperty {
    @State private var state: PaneState<Side>
    @State private var escape = EscapeWatch()

    public init(sideLimit: Int = 2) {
        _state = State(initialValue: PaneState(sideLimit: sideLimit))
    }

    var control: PaneControl<Side> {
        PaneControl(state: $state, escape: escape)
    }

    public var ids: [PaneID] {
        state.panes.map(\.id)
    }

    public var isSplit: Bool {
        state.isSplit
    }

    public var hasHome: Bool {
        state.hasHome
    }

    public var isHomeKey: Bool {
        state.isHomeKey
    }

    public var homeWidth: CGFloat {
        state.homeWidth
    }

    public func isKey(_ id: PaneID) -> Bool {
        state.isKey(id)
    }

    public func contains(_ side: Side.ID) -> Bool {
        state.contains(side)
    }

    @discardableResult
    public func focus(_ id: PaneID) -> Bool {
        control.change { $0.focus(id) }
    }

    @discardableResult
    public func focus(side: Side.ID) -> Bool {
        control.change { $0.focus(side: side) }
    }

    public func place(_ side: Side, homeEdge: PaneEdge = .leading) {
        withAnimation(.opening) { state.place(side, homeEdge: homeEdge) }
    }

    public func moveHome(to edge: PaneEdge) {
        control.stopDragging()
        withAnimation(.opening) { _ = control.change { $0.moveHome(to: edge) } }
    }

    public func close(_ id: PaneID) {
        guard isSplit else { return }
        control.stopDragging()
        withAnimation(.opening) { _ = control.change { $0.close(id) } }
    }

    public func closeSides() {
        control.stopDragging()
        withAnimation(.opening) { state.closeSides() }
    }

    public func showHome(replacingOnlySide: Bool = false, homeEdge: PaneEdge = .leading, isAnimated: Bool = true) {
        if !hasHome {
            control.stopDragging()
        }
        withAnimation(isAnimated ? .opening : nil) {
            state.showHome(replacingOnlySide: replacingOnlySide, homeEdge: homeEdge)
        }
    }

    public func remove(_ sides: Set<Side.ID>) {
        guard sides.contains(where: contains) else { return }
        control.stopDragging()
        control.change { $0.remove(sides) }
    }
}

extension PaneModel where Side.ID: RawRepresentable<String> {
    public var layout: PaneLayout {
        state.layout
    }

    public func sides(in layout: PaneLayout) -> [Side.ID] {
        state.sides(in: layout)
    }

    public func restore(_ layout: PaneLayout, homeEdge: PaneEdge = .leading, side: (Side.ID) -> Side?) {
        control.change { $0.restore(layout, homeEdge: homeEdge, side: side) }
    }
}

extension Animation {
    fileprivate static var opening: Animation {
        .smooth(duration: 0.26)
    }

    fileprivate static var reordering: Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: 0.25)
    }
}

@MainActor
struct PaneControl<Side: Identifiable> {
    @Binding var state: PaneState<Side>
    let escape: EscapeWatch

    @discardableResult
    func change(_ edit: (inout PaneState<Side>) -> Bool) -> Bool {
        var next = state
        guard edit(&next) else { return false }
        state = next
        return true
    }

    func beginDrag(_ id: PaneID, translation: CGFloat, travel: Binding<CGFloat>) {
        var next = state
        guard let move = next.beginDrag(id, translation: translation) else { return }
        travel.wrappedValue = move.travel
        state = next
        escape.start { settle { $0.returnDrag() } }
    }

    func moveDrag(_ id: PaneID, translation: CGFloat, travel: Binding<CGFloat>) {
        var next = state
        guard let move = next.moveDrag(id, translation: translation) else { return }
        travel.wrappedValue = move.travel
        if move.changesPlace {
            withAnimation(.reordering) { state = next }
        }
    }

    func endDrag(_ id: PaneID) {
        settle { $0.endDrag(id) }
    }

    func cancelDrag() {
        escape.stop()
        withoutAnimation { $0.cancelDrag() }
    }

    func stopDragging() {
        escape.stop()
        withoutAnimation { $0.stopDragging() }
    }

    func panesChanged() {
        if withoutAnimation({ $0.stopDraggingIfPanesChanged() }) {
            escape.stop()
        }
    }

    private func settle(_ end: (inout PaneState<Side>) -> Int?) {
        var next = state
        guard let count = end(&next) else { return }
        escape.stop()
        withAnimation(.reordering, completionCriteria: .removed) {
            state = next
        } completion: {
            withoutAnimation { $0.finishSettling(count) }
        }
    }

    @discardableResult
    private func withoutAnimation(_ edit: (inout PaneState<Side>) -> Bool) -> Bool {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        return withTransaction(transaction) { change(edit) }
    }
}

@MainActor
final class EscapeWatch {
    private var monitor: Any?

    func start(_ action: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated(action)
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}
#endif
