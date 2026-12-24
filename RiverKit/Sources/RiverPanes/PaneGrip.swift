#if os(macOS)
import RiverDesign
import SwiftUI

struct PaneDragging {
    let isLifted: Bool
    let onBegan: (CGFloat) -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void
}

extension EnvironmentValues {
    @Entry var paneDragging: PaneDragging?
}

public struct PaneGrip: View {
    private static let dot: CGFloat = 2
    private static let gap: CGFloat = 2

    @Environment(\.paneDragging) private var dragging
    @State private var isHot = false

    public init() {}

    public var body: some View {
        if let dragging {
            let isActive = isHot || dragging.isLifted
            HStack(spacing: Self.gap) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(spacing: Self.gap) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().frame(width: Self.dot, height: Self.dot)
                        }
                    }
                }
            }
            .foregroundStyle(isActive ? Palette.ink : Palette.body)
            .frame(width: Control.height, height: Control.height)
            .background(isActive ? Palette.hover : Palette.chip, in: Control.shape)
            .overlay {
                PaneDragHandle(
                    slack: 4,
                    onBegan: dragging.onBegan,
                    onChanged: dragging.onChanged,
                    onEnded: dragging.onEnded,
                    onHover: { isHot = $0 }
                )
            }
            .help("Drag to move this pane")
            .accessibilityElement()
            .accessibilityLabel("Drag to move this pane")
        }
    }
}
#endif
