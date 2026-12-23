import AppKit
import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct TagBar: View {
    nonisolated private static let space = "tag-bar"
    private static let spacing: CGFloat = 6
    private static let dragSlack: CGFloat = 4
    private static let animationDuration: TimeInterval = 0.25
    private static let reorderAnimation = Animation.timingCurve(0.23, 1, 0.32, 1, duration: animationDuration)

    private struct DragState {
        let tag: String
        let origin: Int
        let baseTags: [String]
        let widths: [CGFloat]
        let homeX: [CGFloat]
        let slots: [CGFloat]
        let slotMidX: [CGFloat]
        var place: Int
        var translation: CGFloat
    }

    private struct SettleState {
        let tag: String
        let origin: Int
        let baseTags: [String]
        let widths: [CGFloat]
        let place: Int
        let targetOffset: CGFloat
    }

    let tags: [String]
    let activeTag: String?
    let renaming: String?
    let autoTaggingTag: String?
    let refreshableTag: String?
    let tagUndo: LibraryModel.TagUndo?
    let isModelReady: Bool
    let tagInfo: (String) -> TagInfo
    let select: (String) -> Void
    let beginRename: (String) -> Void
    let commitRename: (String, String) -> Void
    let cancelRename: () -> Void
    let autoTag: (String) -> Void
    let refreshAutoTag: (String) -> Void
    let removeAutoTags: (String) -> Void
    let undoTagAction: () -> Void
    let hoverUndo: (Bool) -> Void
    let deleteTag: (String) -> Void
    let move: (_ tag: String, _ previous: String?, _ next: String?) -> Void
    let dragging: (Bool) -> Void

    @State private var widths: [String: CGFloat] = [:]
    @State private var frames: [String: CGRect] = [:]
    @State private var drag: DragState?
    @State private var settling: SettleState?
    @State private var settleToken = 0
    @State private var escapeMonitor: Any?

    private var displayedTags: [String] {
        drag?.baseTags ?? settling?.baseTags ?? tags
    }

    private var canDrag: Bool {
        tags.count > 1 && renaming == nil
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(Array(displayedTags.enumerated()), id: \.element) { index, tag in
                let isLifted = drag?.tag == tag
                let isRaised = isLifted || settling?.tag == tag
                pill(for: tag, isLifted: isLifted)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        widths[tag] = width
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                        frames[tag] = frame
                    }
                    .offset(x: xOffset(for: index))
                    .zIndex(isRaised ? 1 : 0)
                    .transaction { transaction in
                        if isLifted {
                            transaction.animation = nil
                        }
                    }
                    .id("tag:\(tag)")
            }
        }
        .coordinateSpace(name: Self.space)
        .onChange(of: tags) { _, next in
            if let drag, Set(next) != Set(drag.baseTags) {
                cancelDrag(animated: false)
            } else if let settling, Set(next) != Set(settling.baseTags) {
                clearSettling()
            }
        }
        .onChange(of: activeTag) { _, _ in
            if drag == nil {
                clearSettling()
            }
        }
        .onChange(of: renaming) { _, next in
            if next != nil {
                cancelDrag(animated: false)
                clearSettling()
            }
        }
        .onDisappear {
            cancelDrag(animated: false)
        }
    }

    @ViewBuilder private func pill(for tag: String, isLifted: Bool) -> some View {
        if activeTag == tag || renaming == tag {
            ActiveTagPill(
                info: tagInfo(tag),
                isRenaming: renaming == tag,
                isWorking: autoTaggingTag == tag,
                showRefresh: refreshableTag == tag,
                undo: tagUndo?.tag == tag ? tagUndo : nil,
                isModelReady: isModelReady,
                isLifted: isLifted,
                canDrag: canDrag,
                isAnyDragging: drag != nil,
                coordinateSpace: Self.space,
                dragSlack: Self.dragSlack,
                pillFrame: frames[tag] ?? .zero,
                beginRename: { beginRename(tag) },
                commitRename: { commitRename(tag, $0) },
                cancelRename: cancelRename,
                runAutoTag: { autoTag(tag) },
                refreshAutoTag: { refreshAutoTag(tag) },
                performUndo: undoTagAction,
                hoverUndo: hoverUndo,
                onDragBegan: { beginDrag(of: tag, translation: $0) },
                onDragChanged: { moveDrag(of: tag, translation: $0) },
                onDragEnded: { endDrag(of: tag) }
            )
            .overlay {
                if renaming != tag {
                    tagContextMenu(for: tag)
                }
            }
        } else {
            InactiveUserTag(
                tag: tag,
                isLifted: isLifted,
                canDrag: canDrag,
                isAnyDragging: drag != nil,
                coordinateSpace: Self.space,
                dragSlack: Self.dragSlack,
                pillFrame: frames[tag] ?? .zero,
                onSelect: { select(tag) },
                onDoubleClick: { beginRename(tag) },
                onDragBegan: { beginDrag(of: tag, translation: $0) },
                onDragChanged: { moveDrag(of: tag, translation: $0) },
                onDragEnded: { endDrag(of: tag) }
            )
            .overlay {
                tagContextMenu(for: tag)
            }
        }
    }

    private func tagContextMenu(for tag: String) -> some View {
        TagContextMenu(
            autoCount: tagInfo(tag).autoCount,
            isModelReady: isModelReady,
            onAutoTag: { autoTag(tag) },
            onRemoveAutoTags: { removeAutoTags(tag) },
            onRename: { beginRename(tag) },
            onDelete: { deleteTag(tag) }
        )
    }

    private func xOffset(for index: Int) -> CGFloat {
        if let drag {
            if index == drag.origin {
                return drag.translation
            }
            return siblingOffset(
                index: index, origin: drag.origin, place: drag.place, draggedWidth: drag.widths[drag.origin]
            )
        }
        if let settling {
            if index == settling.origin {
                return settling.targetOffset
            }
            return siblingOffset(
                index: index, origin: settling.origin, place: settling.place, draggedWidth: settling.widths[settling.origin]
            )
        }
        return 0
    }

    private func siblingOffset(index: Int, origin: Int, place: Int, draggedWidth: CGFloat) -> CGFloat {
        let shift = draggedWidth + Self.spacing
        if origin < place, index > origin, index <= place {
            return -shift
        }
        if place < origin, index >= place, index < origin {
            return shift
        }
        return 0
    }

    private func beginDrag(of tag: String, translation: CGFloat) {
        let currentTags = tags
        guard drag == nil, currentTags.count > 1, renaming == nil,
              let origin = currentTags.firstIndex(of: tag)
        else { return }
        clearSettling()
        let measured = currentTags.map { widths[$0] ?? 0 }
        guard measured.allSatisfy({ $0 > 0 }) else { return }
        var homeX: [CGFloat] = []
        homeX.reserveCapacity(currentTags.count)
        var x: CGFloat = 0
        for width in measured {
            homeX.append(x)
            x += width + Self.spacing
        }
        let draggedWidth = measured[origin]
        var otherWidths = measured
        otherWidths.remove(at: origin)
        var slots: [CGFloat] = []
        slots.reserveCapacity(currentTags.count)
        var slotX: CGFloat = 0
        for place in 0..<currentTags.count {
            slots.append(slotX)
            if place < otherWidths.count {
                slotX += otherWidths[place] + Self.spacing
            }
        }
        let slotMidX = slots.map { $0 + draggedWidth / 2 }
        drag = DragState(
            tag: tag,
            origin: origin,
            baseTags: currentTags,
            widths: measured,
            homeX: homeX,
            slots: slots,
            slotMidX: slotMidX,
            place: origin,
            translation: translation
        )
        dragging(true)
        installEscapeMonitor()
        moveDrag(of: tag, translation: translation)
    }

    private func moveDrag(of tag: String, translation: CGFloat) {
        guard var current = drag, current.tag == tag else { return }
        let midX = current.homeX[current.origin] + current.widths[current.origin] / 2 + translation
        let place = current.slotMidX.indices.min {
            abs(current.slotMidX[$0] - midX) < abs(current.slotMidX[$1] - midX)
        } ?? current.place
        current.translation = translation
        if place != current.place {
            current.place = place
            withAnimation(Self.reorderAnimation) {
                drag = current
            }
        } else {
            drag = current
        }
    }

    private func endDrag(of tag: String) {
        guard let current = drag, current.tag == tag else { return }
        removeEscapeMonitor()
        settleToken += 1
        let token = settleToken
        let targetOffset = current.slots[current.place] - current.homeX[current.origin]
        let nextSettling = SettleState(
            tag: current.tag,
            origin: current.origin,
            baseTags: current.baseTags,
            widths: current.widths,
            place: current.place,
            targetOffset: targetOffset
        )
        withAnimation(Self.reorderAnimation, completionCriteria: .removed) {
            drag = nil
            settling = nextSettling
        } completion: {
            guard settleToken == token else { return }
            clearSettling()
        }
        dragging(false)
        if current.place != current.origin {
            var others = current.baseTags
            let moved = others.remove(at: current.origin)
            let previous = current.place > 0 ? others[current.place - 1] : nil
            let next = current.place < others.count ? others[current.place] : nil
            move(moved, previous, next)
        }
    }

    private func cancelDrag(animated: Bool) {
        guard let current = drag else { return }
        removeEscapeMonitor()
        if animated {
            settleToken += 1
            let token = settleToken
            let nextSettling = SettleState(
                tag: current.tag,
                origin: current.origin,
                baseTags: current.baseTags,
                widths: current.widths,
                place: current.origin,
                targetOffset: 0
            )
            withAnimation(Self.reorderAnimation, completionCriteria: .removed) {
                drag = nil
                settling = nextSettling
            } completion: {
                guard settleToken == token else { return }
                clearSettling()
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                drag = nil
                settling = nil
            }
        }
        dragging(false)
    }

    private func clearSettling() {
        guard settling != nil else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            settling = nil
        }
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated {
                cancelDrag(animated: true)
            }
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
    }
}

private struct InactiveUserTag: View {
    let tag: String
    let isLifted: Bool
    let canDrag: Bool
    let isAnyDragging: Bool
    let coordinateSpace: String
    let dragSlack: CGFloat
    let pillFrame: CGRect
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onDragBegan: (CGFloat) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false
    @State private var isDragging = false

    private var showHover: Bool {
        isHovered && !isAnyDragging
    }

    var body: some View {
        Text("#\(tag)")
            .font(Control.strong)
            .foregroundStyle(isLifted || showHover ? Palette.ink : Palette.gray)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .frame(height: Control.height)
            .background {
                if isLifted {
                    Control.shape
                        .fill(Palette.raised)
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                    Control.shape
                        .strokeBorder(Palette.edge)
                }
            }
            .opacity(isPressed ? 0.6 : 1)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: showHover)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
                    .onChanged { value in
                        let dx = value.location.x - value.startLocation.x
                        let dy = value.location.y - value.startLocation.y
                        if isDragging {
                            onDragChanged(dx)
                            return
                        }
                        if canDrag, hypot(dx, dy) > dragSlack {
                            isDragging = true
                            isPressed = false
                            onDragBegan(dx)
                            return
                        }
                        isPressed = pillFrame.contains(value.location)
                    }
                    .onEnded { value in
                        let wasDragging = isDragging
                        isDragging = false
                        isPressed = false
                        if wasDragging {
                            onDragEnded()
                            return
                        }
                        if pillFrame.contains(value.location) {
                            if NSApp.currentEvent?.clickCount == 2 {
                                onDoubleClick()
                            } else {
                                onSelect()
                            }
                        }
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onSelect)
    }
}

private struct ActiveTagPill: View {
    let info: TagInfo
    let isRenaming: Bool
    let isWorking: Bool
    let showRefresh: Bool
    let undo: LibraryModel.TagUndo?
    let isModelReady: Bool
    let isLifted: Bool
    let canDrag: Bool
    let isAnyDragging: Bool
    let coordinateSpace: String
    let dragSlack: CGFloat
    let pillFrame: CGRect
    let beginRename: () -> Void
    let commitRename: (String) -> Void
    let cancelRename: () -> Void
    let runAutoTag: () -> Void
    let refreshAutoTag: () -> Void
    let performUndo: () -> Void
    let hoverUndo: (Bool) -> Void
    let onDragBegan: (CGFloat) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void

    @State private var isDragging = false

    var body: some View {
        if isRenaming {
            TagDraftPill(
                initial: info.name,
                accessibilityLabel: "Rename tag",
                commit: commitRename,
                cancel: cancelRename
            )
        } else {
            HStack(spacing: 4) {
                Text("#\(info.name)")
                    .font(Control.strong)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, 11)
                    .padding(.trailing, 4)
                    .frame(height: Control.height)
                    .contentShape(.rect)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
                            .onChanged { value in
                                let dx = value.location.x - value.startLocation.x
                                let dy = value.location.y - value.startLocation.y
                                if isDragging {
                                    onDragChanged(dx)
                                    return
                                }
                                if canDrag, hypot(dx, dy) > dragSlack {
                                    isDragging = true
                                    onDragBegan(dx)
                                }
                            }
                            .onEnded { value in
                                let wasDragging = isDragging
                                isDragging = false
                                if wasDragging {
                                    onDragEnded()
                                    return
                                }
                                if pillFrame.contains(value.location), NSApp.currentEvent?.clickCount == 2 {
                                    beginRename()
                                }
                            }
                    )

                Rectangle()
                    .fill(Palette.faint)
                    .frame(width: 1, height: 12)

                HStack(spacing: 2) {
                    if isWorking {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.72)
                            .frame(width: 22, height: 20)
                    } else {
                        PillIconButton(
                            symbol: "bolt",
                            label: isModelReady ? "Auto-tag" : "Preparing model…",
                            isEnabled: isModelReady,
                            showTooltip: !isAnyDragging,
                            action: runAutoTag
                        )
                    }
                    PillIconButton(
                        symbol: "pencil",
                        label: "Rename",
                        showTooltip: !isAnyDragging,
                        action: beginRename
                    )
                    if showRefresh, !isWorking {
                        PillIconButton(
                            symbol: "arrow.clockwise",
                            label: isModelReady ? "Refresh auto-tags" : "Preparing model…",
                            isActive: true,
                            isEnabled: isModelReady,
                            showTooltip: !isAnyDragging,
                            action: refreshAutoTag
                        )
                    }
                    if let undo, !isWorking {
                        PillIconButton(
                            symbol: "arrow.uturn.backward",
                            label: undo.label,
                            isActive: true,
                            showTooltip: !isAnyDragging,
                            onHoverChange: hoverUndo,
                            action: performUndo
                        )
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(height: Control.height)
            .background {
                if isLifted {
                    Control.shape
                        .fill(Palette.raised)
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                    Control.shape
                        .fill(Palette.chip)
                    Control.shape
                        .strokeBorder(Palette.edge)
                } else {
                    Control.shape
                        .fill(Palette.chip)
                }
            }
        }
    }
}

private struct TagContextMenu: NSViewRepresentable {
    let autoCount: Int
    let isModelReady: Bool
    let onAutoTag: () -> Void
    let onRemoveAutoTags: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    func makeNSView(context: Context) -> TagContextMenuView {
        let view = TagContextMenuView()
        update(view)
        return view
    }

    func updateNSView(_ view: TagContextMenuView, context: Context) {
        update(view)
    }

    private func update(_ view: TagContextMenuView) {
        view.autoCount = autoCount
        view.isModelReady = isModelReady
        view.onAutoTag = onAutoTag
        view.onRemoveAutoTags = onRemoveAutoTags
        view.onRename = onRename
        view.onDelete = onDelete
    }
}

@MainActor
private final class TagContextMenuView: NSView {
    var autoCount = 0
    var isModelReady = false
    var onAutoTag: () -> Void = {}
    var onRemoveAutoTags: () -> Void = {}
    var onRename: () -> Void = {}
    var onDelete: () -> Void = {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        let isContextClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isContextClick else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(local) ? self : nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let autoTagItem = NSMenuItem(title: "Run Auto-tag", action: #selector(runAutoTag), keyEquivalent: "")
        autoTagItem.target = self
        autoTagItem.isEnabled = isModelReady
        autoTagItem.image = NSImage(systemSymbolName: "bolt", accessibilityDescription: nil)
        menu.addItem(autoTagItem)

        if autoCount > 0 {
            let title = "Remove \(autoCount) Auto-\(autoCount == 1 ? "tag" : "tags")"
            let removeItem = NSMenuItem(title: title, action: #selector(removeAutoTags), keyEquivalent: "")
            removeItem.target = self
            removeItem.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            menu.addItem(removeItem)
        }

        menu.addItem(.separator())

        let renameItem = NSMenuItem(title: "Rename", action: #selector(renameTag), keyEquivalent: "")
        renameItem.target = self
        renameItem.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
        menu.addItem(renameItem)

        let deleteItem = NSMenuItem(title: "Delete Tag", action: #selector(deleteTag), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        menu.addItem(deleteItem)

        return menu
    }

    @objc private func runAutoTag() {
        onAutoTag()
    }

    @objc private func removeAutoTags() {
        onRemoveAutoTags()
    }

    @objc private func renameTag() {
        onRename()
    }

    @objc private func deleteTag() {
        onDelete()
    }
}
