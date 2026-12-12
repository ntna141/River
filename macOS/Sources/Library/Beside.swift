import AppKit
import RiverCore
import RiverKit
import RiverMacKit
import SwiftUI

struct BesideNote: Identifiable {
    struct Kept: Equatable {
        let id: Item.ID
        let width: CGFloat?
    }

    static let minWidth: CGFloat = 456
    static let soloWidth: CGFloat = 380
    static let limit = 2

    let id = UUID()
    let entry: LibraryEntry
    var width: CGFloat?
    var shownWidth: CGFloat = 0
    var caret: MarkdownEditor.Controller.Place?
    var focusCount = 0

    var kept: Kept {
        Kept(id: entry.id, width: width)
    }

    static func saved() -> [Kept] {
        let ids = UserDefaults.standard.stringArray(forKey: PreferenceKey.besideNotes) ?? []
        let widths = UserDefaults.standard.array(forKey: PreferenceKey.besideWidths) as? [Double] ?? []
        return ids.enumerated().map { place, id in
            let width = widths.indices.contains(place) ? widths[place] : 0
            return Kept(id: Item.ID(rawValue: id), width: width > 0 ? CGFloat(width) : nil)
        }
    }

    static func save(_ notes: [BesideNote]) {
        UserDefaults.standard.set(notes.map(\.entry.id.rawValue), forKey: PreferenceKey.besideNotes)
        UserDefaults.standard.set(notes.map { Double($0.width ?? 0) }, forKey: PreferenceKey.besideWidths)
    }
}

struct BesidePane: View {
    let library: Library
    let note: BesideNote
    let tag: String?
    let isKey: Bool
    let isEscapeOn: Bool
    let maxWidth: CGFloat
    let close: () -> Void
    let pick: (String) -> Void
    let openScreenshot: (() -> Void)?
    let focus: () -> Void
    let resize: (CGFloat?) -> Void
    let measure: (CGFloat) -> Void
    @State private var toast = Toast()

    var body: some View {
        ArticleView(
            library: library, entry: note.entry, tag: tag, isEscapeOn: isEscapeOn, isBeside: true, isKey: isKey,
            caret: note.caret, focusCount: note.focusCount,
            close: close, pick: pick, openScreenshot: openScreenshot
        )
        .environment(toast)
        .padding(.leading, SplitDivider.grip)
        .frame(minWidth: BesideNote.minWidth, maxWidth: .infinity)
        .background(Palette.page.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measure($0) }
        .background(PaneClicks(action: focus))
        .overlay(alignment: .leading) {
            SplitDivider(width: note.shownWidth, limit: maxWidth, resize: resize)
        }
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
            if window.contentView?.hitTest(event.locationInWindow) is SplitHandle.Grip {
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
