import AppKit
import RiverDesign
import RiverEditor
import RiverLibrary
import RiverMacCapture
import RiverUI
import SwiftUI

enum PaneID: Hashable {
    case library
    case note(UUID)
}

struct BesideNote: Identifiable {
    static let minWidth: CGFloat = 456
    static let soloWidth: CGFloat = 380
    static let limit = 2

    let id = UUID()
    let entry: LibraryEntry
    var caret: MarkdownEditor.Controller.Place?
    var focusCount = 0
}

struct Pane: Identifiable {
    enum Kind {
        case library
        case note(BesideNote)
    }

    enum SavedKind: Equatable {
        case library
        case note(Item.ID)
    }

    struct Kept: Equatable {
        let kind: SavedKind
        let width: CGFloat?
    }

    private static let libraryToken = "library"

    let id: PaneID
    var kind: Kind
    var width: CGFloat?
    var shownWidth: CGFloat = 0

    static var library: Pane {
        Pane(id: .library, kind: .library)
    }

    static func note(_ note: BesideNote, width: CGFloat? = nil) -> Pane {
        Pane(id: .note(note.id), kind: .note(note), width: width)
    }

    var isLibrary: Bool {
        id == .library
    }

    var note: BesideNote? {
        if case .note(let note) = kind { note } else { nil }
    }

    var kept: Kept {
        switch kind {
        case .library:
            Kept(kind: .library, width: width)
        case .note(let note):
            Kept(kind: .note(note.entry.id), width: width)
        }
    }

    static func saved() -> [Kept] {
        let tokens = UserDefaults.standard.stringArray(forKey: PreferenceKey.besideNotes) ?? []
        let widths = UserDefaults.standard.array(forKey: PreferenceKey.besideWidths) as? [Double] ?? []
        return tokens.enumerated().map { place, token in
            let width = widths.indices.contains(place) ? widths[place] : 0
            let kind: SavedKind = token == libraryToken ? .library : .note(Item.ID(rawValue: token))
            return Kept(kind: kind, width: width > 0 ? CGFloat(width) : nil)
        }
    }

    static func save(_ panes: [Pane]) {
        guard panes.count > 1 else {
            UserDefaults.standard.set([String](), forKey: PreferenceKey.besideNotes)
            UserDefaults.standard.set([Double](), forKey: PreferenceKey.besideWidths)
            return
        }
        let tokens = panes.map { pane in
            switch pane.kind {
            case .library: libraryToken
            case .note(let note): note.entry.id.rawValue
            }
        }
        let widths = panes.map { Double($0.width ?? 0) }
        UserDefaults.standard.set(tokens, forKey: PreferenceKey.besideNotes)
        UserDefaults.standard.set(widths, forKey: PreferenceKey.besideWidths)
    }
}

enum PaneReorder {
    static let dragSlack: CGFloat = 4
    static let animationDuration: TimeInterval = 0.25
    static let animation = Animation.timingCurve(0.23, 1, 0.32, 1, duration: animationDuration)

    enum Phase {
        case idle
        case dragging(Drag)
        case settling(Settle)

        var baseOrder: [PaneID]? {
            switch self {
            case .idle: nil
            case .dragging(let drag): drag.baseOrder
            case .settling(let settle): settle.baseOrder
            }
        }

        var liftedID: PaneID? {
            if case .dragging(let drag) = self { drag.id } else { nil }
        }

        var raisedID: PaneID? {
            switch self {
            case .idle: nil
            case .dragging(let drag): drag.id
            case .settling(let settle): settle.id
            }
        }

        var isActive: Bool {
            switch self {
            case .idle: false
            case .dragging, .settling: true
            }
        }
    }

    struct Drag {
        let id: PaneID
        let origin: Int
        let baseOrder: [PaneID]
        let widths: [CGFloat]
        let homeX: [CGFloat]
        let slots: [CGFloat]
        let slotMidX: [CGFloat]
        let totalWidth: CGFloat
        var place: Int
        var translation: CGFloat
    }

    struct Settle {
        let id: PaneID
        let origin: Int
        let baseOrder: [PaneID]
        let widths: [CGFloat]
        let place: Int
        let targetOffset: CGFloat
    }

    static func begin(id: PaneID, panes: [Pane], translation: CGFloat) -> Drag? {
        guard panes.count > 1, let origin = panes.firstIndex(where: { $0.id == id }) else { return nil }
        let widths = panes.map(\.shownWidth)
        guard widths.allSatisfy({ $0 > 0 }) else { return nil }
        var homeX: [CGFloat] = []
        homeX.reserveCapacity(widths.count)
        var x: CGFloat = 0
        for width in widths {
            homeX.append(x)
            x += width
        }
        let draggedWidth = widths[origin]
        var otherWidths = widths
        otherWidths.remove(at: origin)
        var slots: [CGFloat] = []
        slots.reserveCapacity(widths.count)
        var slotX: CGFloat = 0
        for place in 0..<widths.count {
            slots.append(slotX)
            if place < otherWidths.count {
                slotX += otherWidths[place]
            }
        }
        let slotMidX = slots.map { $0 + draggedWidth / 2 }
        var drag = Drag(
            id: id,
            origin: origin,
            baseOrder: panes.map(\.id),
            widths: widths,
            homeX: homeX,
            slots: slots,
            slotMidX: slotMidX,
            totalWidth: x,
            place: origin,
            translation: 0
        )
        _ = update(&drag, translation: translation)
        return drag
    }

    static func update(_ drag: inout Drag, translation: CGFloat) -> Bool {
        let minDX = -drag.homeX[drag.origin]
        let maxDX = drag.totalWidth - drag.widths[drag.origin] - drag.homeX[drag.origin]
        let clamped = min(max(translation, minDX), maxDX)
        let midX = drag.homeX[drag.origin] + drag.widths[drag.origin] / 2 + clamped
        let place = drag.slotMidX.indices.min {
            abs(drag.slotMidX[$0] - midX) < abs(drag.slotMidX[$1] - midX)
        } ?? drag.place
        drag.translation = clamped
        let changed = place != drag.place
        drag.place = place
        return changed
    }

    static func xOffset(index: Int, phase: Phase) -> CGFloat {
        switch phase {
        case .idle:
            return 0
        case .dragging(let drag):
            if index == drag.origin {
                return drag.translation
            }
            return siblingOffset(index: index, origin: drag.origin, place: drag.place, draggedWidth: drag.widths[drag.origin])
        case .settling(let settle):
            if index == settle.origin {
                return settle.targetOffset
            }
            return siblingOffset(
                index: index, origin: settle.origin, place: settle.place, draggedWidth: settle.widths[settle.origin]
            )
        }
    }

    private static func siblingOffset(index: Int, origin: Int, place: Int, draggedWidth: CGFloat) -> CGFloat {
        if origin < place, index > origin, index <= place {
            return -draggedWidth
        }
        if place < origin, index >= place, index < origin {
            return draggedWidth
        }
        return 0
    }
}

enum PaneRole {
    case soloLibrary
    case splitLibrary
    case soloNote(BesideNote)
    case splitNote(BesideNote, showsLibraryButton: Bool)
}

enum SlotState {
    enum DragVisual {
        case idle
        case lifted
        case sibling
    }

    case solo
    case split(hasDivider: Bool, drag: DragVisual)
}

struct Workspace {
    private(set) var panes: [Pane] = [.library]
    private(set) var keyPane: PaneID = .library
    var reorder: PaneReorder.Phase = .idle

    var isSplit: Bool {
        panes.count > 1
    }

    var hasLibrary: Bool {
        panes.contains { $0.isLibrary }
    }

    var isMainKey: Bool {
        hasLibrary && (!isSplit || keyPane == .library)
    }

    var displayedPanes: [Pane] {
        guard let order = reorder.baseOrder else { return panes }
        let byID = Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0) })
        let ordered = order.compactMap { byID[$0] }
        return ordered.count == panes.count ? ordered : panes
    }

    func isKey(_ id: PaneID) -> Bool {
        !isSplit || keyPane == id
    }

    func containsNote(_ id: Item.ID) -> Bool {
        panes.contains { $0.note?.entry.id == id }
    }

    func role(for pane: Pane, at index: Int) -> PaneRole {
        switch pane.kind {
        case .library:
            return isSplit ? .splitLibrary : .soloLibrary
        case .note(let note):
            if !isSplit {
                return .soloNote(note)
            }
            return .splitNote(note, showsLibraryButton: !hasLibrary && index == 0)
        }
    }

    func slotState(for pane: Pane, at index: Int) -> SlotState {
        guard isSplit else { return .solo }
        let drag: SlotState.DragVisual = if reorder.liftedID == pane.id {
            .lifted
        } else if reorder.isActive {
            .sibling
        } else {
            .idle
        }
        return .split(hasDivider: index > 0, drag: drag)
    }

    func maxWidth(of id: PaneID) -> CGFloat {
        guard let place = panes.firstIndex(where: { $0.id == id }), place > 0 else { return BesideNote.minWidth }
        let neighbour = panes[place - 1].shownWidth
        return panes[place].shownWidth + neighbour - BesideNote.minWidth
    }

    mutating func focus(_ id: PaneID) -> Bool {
        guard keyPane != id, panes.contains(where: { $0.id == id }) else { return false }
        keyPane = id
        return true
    }

    mutating func focusNote(_ entryID: Item.ID) -> Bool {
        guard let shown = panes.firstIndex(where: { $0.note?.entry.id == entryID }),
              case .note(var note) = panes[shown].kind
        else { return false }
        note.focusCount += 1
        panes[shown].kind = .note(note)
        keyPane = panes[shown].id
        return true
    }

    mutating func place(_ entry: LibraryEntry, caret: MarkdownEditor.Controller.Place? = nil) {
        if focusNote(entry.id) {
            return
        }
        let noteIndices = panes.indices.filter { !panes[$0].isLibrary }
        if noteIndices.count == BesideNote.limit {
            let drop = noteIndices.last { panes[$0].id != keyPane } ?? noteIndices[noteIndices.count - 1]
            panes.remove(at: drop)
        }
        var note = BesideNote(entry: entry)
        note.caret = caret
        let pane = Pane.note(note)
        panes.append(pane)
        keyPane = pane.id
    }

    mutating func close(_ id: PaneID) -> Bool {
        guard panes.count > 1 else { return false }
        panes.removeAll { $0.id == id }
        normalize()
        return true
    }

    mutating func returnToLibrary() {
        panes = [.library]
        keyPane = .library
    }

    mutating func showLibrary(replaceSolo: Bool = false) {
        if hasLibrary {
            keyPane = .library
            return
        }
        if replaceSolo && panes.count == 1 {
            panes = [.library]
            keyPane = .library
            return
        }
        for index in panes.indices {
            panes[index].width = nil
        }
        panes.insert(.library, at: 0)
        keyPane = .library
    }

    mutating func removeNotes(holding ids: Set<Item.ID>) -> Bool {
        let gone = Set(panes.compactMap { pane -> PaneID? in
            guard let note = pane.note, ids.contains(note.entry.id) else { return nil }
            return pane.id
        })
        guard !gone.isEmpty else { return false }
        panes.removeAll { gone.contains($0.id) }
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

    mutating func measure(_ id: PaneID, _ width: CGFloat) {
        guard let place = panes.firstIndex(where: { $0.id == id }), panes[place].shownWidth != width else { return }
        panes[place].shownWidth = width
    }

    mutating func commitOrder(from origin: Int, to place: Int, widths: [CGFloat]) {
        guard panes.indices.contains(origin), panes.indices.contains(place) else { return }
        let hasCustomWidth = panes.contains { $0.width != nil }
        var reordered = panes
        var reorderedWidths = widths
        let moved = reordered.remove(at: origin)
        let movedWidth = reorderedWidths.remove(at: origin)
        reordered.insert(moved, at: place)
        reorderedWidths.insert(movedWidth, at: place)
        if hasCustomWidth {
            reordered[0].width = nil
            for index in reordered.indices where index > 0 {
                reordered[index].width = reorderedWidths[index]
            }
        } else {
            for index in reordered.indices {
                reordered[index].width = nil
            }
        }
        panes = reordered
    }

    mutating func restore(_ restored: [Pane]) {
        guard panes.count == 1, hasLibrary, restored.count > 1 else { return }
        var next = restored
        next[0].width = nil
        panes = next
        normalize()
    }

    private mutating func normalize() {
        if panes.isEmpty {
            panes = [.library]
        }
        if panes.count == 1 {
            panes[0].width = nil
        }
        if !panes.contains(where: { $0.id == keyPane }) {
            keyPane = panes.first?.id ?? .library
        }
    }
}

struct BesidePane: View {
    let library: Library
    let note: BesideNote
    let tag: String?
    let chrome: ArticleView.Chrome
    let isKey: Bool
    let isEscapeOn: Bool
    let pick: (String) -> Void
    let openCapture: (() -> Void)?
    @State private var toast = Toast()

    var body: some View {
        ArticleView(
            library: library, entry: note.entry, tag: tag,
            chrome: chrome, keepsEditor: true, isEscapeOn: isEscapeOn, isKey: isKey,
            caret: note.caret, focusCount: note.focusCount,
            pick: pick, openCapture: openCapture
        )
        .environment(toast)
        .background(Palette.page.ignoresSafeArea())
    }
}

struct PaneSlot<Content: View>: View {
    let width: CGFloat
    let limit: CGFloat
    let state: SlotState
    let focus: () -> Void
    let resize: (CGFloat?) -> Void
    let measure: (CGFloat) -> Void
    let onDragBegan: (CGFloat) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let content: Content
    @State private var isHandleHot = false

    init(
        width: CGFloat,
        limit: CGFloat,
        state: SlotState,
        focus: @escaping () -> Void,
        resize: @escaping (CGFloat?) -> Void,
        measure: @escaping (CGFloat) -> Void,
        onDragBegan: @escaping (CGFloat) -> Void,
        onDragChanged: @escaping (CGFloat) -> Void,
        onDragEnded: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.width = width
        self.limit = limit
        self.state = state
        self.focus = focus
        self.resize = resize
        self.measure = measure
        self.onDragBegan = onDragBegan
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        self.content = content()
    }

    private var minWidth: CGFloat {
        switch state {
        case .solo: BesideNote.soloWidth
        case .split: BesideNote.minWidth
        }
    }

    private var isLifted: Bool {
        if case .split(_, .lifted) = state { true } else { false }
    }

    var body: some View {
        content
            .frame(minWidth: minWidth, maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measure($0) }
            .background(PaneClicks(action: focus))
            .overlay(alignment: .leading) {
                if case .split(true, let drag) = state {
                    switch drag {
                    case .idle:
                        SplitDivider(width: width, limit: limit, resize: resize)
                    case .lifted, .sibling:
                        Rectangle()
                            .fill(Palette.line)
                            .frame(width: 1)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .top) {
                if case .split(let hasDivider, let drag) = state {
                    PaneDragBar(
                        drag: drag,
                        isHot: $isHandleHot,
                        onBegan: onDragBegan,
                        onChanged: onDragChanged,
                        onEnded: onDragEnded
                    )
                    .padding(.leading, hasDivider ? SplitDivider.grip : 0)
                }
            }
            .overlay {
                if isLifted {
                    HStack(spacing: 0) {
                        Rectangle().fill(Palette.line).frame(width: 1)
                        Spacer(minLength: 0)
                        Rectangle().fill(Palette.line).frame(width: 1)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .leading) {
                if isLifted {
                    LinearGradient(colors: [.clear, .black.opacity(0.14)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 18)
                        .offset(x: -18)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                if isLifted {
                    LinearGradient(colors: [.black.opacity(0.14), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 18)
                        .offset(x: 18)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct PaneDragBar: View {
    let drag: SlotState.DragVisual
    @Binding var isHot: Bool
    let onBegan: (CGFloat) -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    private var isVisible: Bool {
        switch drag {
        case .lifted: true
        case .idle: isHot
        case .sibling: false
        }
    }

    var body: some View {
        PaneDragHandle(
            slack: PaneReorder.dragSlack,
            onBegan: onBegan,
            onChanged: onChanged,
            onEnded: onEnded,
            onHover: { isHot = $0 }
        )
        .frame(maxWidth: .infinity)
        .frame(height: 16)
        .overlay {
            Capsule()
                .fill(drag == .lifted ? Palette.ink.opacity(0.45) : Palette.gray.opacity(0.45))
                .frame(width: 34, height: 4)
                .opacity(isVisible ? 1 : 0)
                .animation(.easeOut(duration: 0.14), value: isVisible)
                .allowsHitTesting(false)
        }
    }
}

struct PaneDragHandle: NSViewRepresentable {
    let slack: CGFloat
    let onBegan: (CGFloat) -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void
    let onHover: (Bool) -> Void

    final class Grip: NSView {
        var slack: CGFloat = 4
        var onBegan: (CGFloat) -> Void = { _ in }
        var onChanged: (CGFloat) -> Void = { _ in }
        var onEnded: () -> Void = {}
        var onHover: (Bool) -> Void = { _ in }
        private var start: CGPoint?
        private var isDragging = false
        private var isHot = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func heat(_ hot: Bool) {
            guard isHot != hot else { return }
            isHot = hot
            onHover(hot)
        }

        private func holds(_ event: NSEvent) -> Bool {
            bounds.contains(convert(event.locationInWindow, from: nil))
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
        }

        override func cursorUpdate(with event: NSEvent) {
            (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
        }

        override func mouseEntered(with event: NSEvent) {
            (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
            heat(true)
        }

        override func mouseMoved(with event: NSEvent) {
            (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
            heat(true)
        }

        override func mouseExited(with event: NSEvent) {
            if start == nil, !holds(event) {
                heat(false)
            }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override var mouseDownCanMoveWindow: Bool {
            false
        }

        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            isDragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let dx = event.locationInWindow.x - start.x
            let dy = event.locationInWindow.y - start.y
            NSCursor.closedHand.set()
            if isDragging {
                onChanged(dx)
                return
            }
            if hypot(dx, dy) > slack {
                isDragging = true
                onBegan(dx)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            let wasDragging = isDragging
            start = nil
            isDragging = false
            if wasDragging {
                onEnded()
            }
            let inside = holds(event)
            heat(inside)
            (inside ? NSCursor.openHand : NSCursor.arrow).set()
        }
    }

    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        update(grip)
        return grip
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Grip, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ grip: Grip, context: Context) {
        update(grip)
    }

    private func update(_ grip: Grip) {
        grip.slack = slack
        grip.onBegan = onBegan
        grip.onChanged = onChanged
        grip.onEnded = onEnded
        grip.onHover = onHover
    }
}

struct SplitDivider: View {
    static let grip: CGFloat = 10

    let width: CGFloat
    let limit: CGFloat
    let resize: (CGFloat?) -> Void
    @State private var pull: CGFloat?
    @State private var isHot = false

    var body: some View {
        SplitHandle(
            width: width,
            drag: { pull = min(max($0, BesideNote.minWidth), max(limit, BesideNote.minWidth)).rounded() },
            drop: {
                if let pull, pull != width {
                    resize(pull)
                }
                pull = nil
            },
            reset: { resize(nil) },
            hover: { isHot = $0 }
        )
        .frame(width: Self.grip)
        .pointerStyle(.columnResize)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(isHot && pull == nil ? Palette.faint : Palette.line)
                .frame(width: 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            if let pull {
                Rectangle()
                    .fill(Palette.gray)
                    .frame(width: 2)
                    .ignoresSafeArea()
                    .offset(x: width - pull)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.12), value: isHot)
    }
}

struct SplitWidth: LayoutValueKey {
    static let defaultValue: CGFloat? = nil
}

struct SplitLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let least = subviews.count == 1 ? BesideNote.soloWidth : BesideNote.minWidth * CGFloat(subviews.count)
        let heights = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: BesideNote.minWidth, height: proposal.height)).height
        }
        return CGSize(width: max(proposal.width ?? least, least), height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(in: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width
        }
    }

    private func widths(in total: CGFloat, subviews: Subviews) -> [CGFloat] {
        var spare = max(total - BesideNote.minWidth * CGFloat(subviews.count), 0)
        let widths = subviews.map { subview -> CGFloat? in
            guard let wanted = subview[SplitWidth.self] else { return nil }
            let extra = min(max(wanted - BesideNote.minWidth, 0), spare)
            spare -= extra
            return BesideNote.minWidth + extra
        }
        let shared = widths.filter { $0 == nil }.count
        let share = shared == 0 ? 0 : (spare / CGFloat(shared)).rounded(.down)
        var placed = widths.map { ($0 ?? BesideNote.minWidth + share).rounded(.down) }
        if let first = placed.indices.first {
            placed[first] += total - placed.reduce(0, +)
        }
        return placed
    }
}

struct PaneClicks: NSViewRepresentable {
    let action: () -> Void

    final class Watcher: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated {
                    self?.handle(event)
                }
                return event
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            let hit = window.contentView?.hitTest(event.locationInWindow)
            if hit is SplitHandle.Grip || hit is PaneDragHandle.Grip {
                return
            }
            action()
        }
    }

    func makeNSView(context: Context) -> Watcher {
        let watcher = Watcher()
        watcher.action = action
        return watcher
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Watcher, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ watcher: Watcher, context: Context) {
        watcher.action = action
    }

    static func dismantleNSView(_ watcher: Watcher, coordinator: ()) {
        watcher.stop()
    }
}

struct SplitHandle: NSViewRepresentable {
    let width: CGFloat
    let drag: (CGFloat) -> Void
    let drop: () -> Void
    let reset: () -> Void
    let hover: (Bool) -> Void

    final class Grip: NSView {
        var width: CGFloat = 0
        var drag: (CGFloat) -> Void = { _ in }
        var drop: () -> Void = {}
        var reset: () -> Void = {}
        var hover: (Bool) -> Void = { _ in }
        private var start: (x: CGFloat, width: CGFloat)?
        private var isHot = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func heat(_ hot: Bool) {
            guard isHot != hot else { return }
            isHot = hot
            hover(hot)
        }

        private func holds(_ event: NSEvent) -> Bool {
            bounds.contains(convert(event.locationInWindow, from: nil))
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .columnResize)
        }

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.columnResize.set()
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.columnResize.set()
            heat(true)
        }

        override func mouseMoved(with event: NSEvent) {
            NSCursor.columnResize.set()
            heat(true)
        }

        override func mouseExited(with event: NSEvent) {
            if start == nil, !holds(event) {
                heat(false)
            }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override var mouseDownCanMoveWindow: Bool {
            false
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                start = nil
                reset()
                return
            }
            start = (event.locationInWindow.x, width)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            NSCursor.columnResize.set()
            drag(start.width + start.x - event.locationInWindow.x)
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            drop()
            heat(holds(event))
        }
    }

    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        update(grip)
        return grip
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Grip, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ grip: Grip, context: Context) {
        update(grip)
    }

    private func update(_ grip: Grip) {
        grip.width = width
        grip.drag = drag
        grip.drop = drop
        grip.reset = reset
        grip.hover = hover
    }
}
