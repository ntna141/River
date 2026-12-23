#if os(macOS)
import RiverDesign
import SwiftUI

enum PaneSlotState {
    enum Drag {
        case idle, lifted, sibling
    }

    case solo
    case split(hasDivider: Bool, drag: Drag)
}

struct PaneSlot<Content: View>: View {
    let width: CGFloat
    let limit: CGFloat
    let state: PaneSlotState
    let focus: () -> Void
    let resize: (CGFloat?) -> Void
    let measure: (CGFloat) -> Void
    let onDragBegan: (CGFloat) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    @ViewBuilder let content: Content
    @State private var isHandleHot = false

    private var minWidth: CGFloat {
        switch state {
        case .solo: PaneWidths.leastAlone
        case .split: PaneWidths.least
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
    let drag: PaneSlotState.Drag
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
            slack: 4,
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
            drag: { pull = min(max($0, PaneWidths.least), max(limit, PaneWidths.least)).rounded() },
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
#endif
