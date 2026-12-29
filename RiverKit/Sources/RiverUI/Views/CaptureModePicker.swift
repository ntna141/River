import RiverDesign
import SwiftUI

public struct CaptureModePicker: View {
    @Binding private var showsText: Bool
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragging: Bool?

    private static let segmentWidth: CGFloat = 96

    public init(showsText: Binding<Bool>) {
        _showsText = showsText
    }

    public var body: some View {
        HStack(spacing: 0) {
            segment("Preview", systemImage: "photo", text: false)
            segment("Text", systemImage: "text.alignleft", text: true)
                .anchorPreference(key: CaptureControlKey.self, value: .bounds) { [.text: $0] }
        }
        .background(alignment: (dragging ?? showsText) ? .trailing : .leading) {
            Control.chip
                .fill(Palette.knob)
                .frame(width: Self.segmentWidth)
                .shadow(color: Palette.float, radius: 1, y: 1)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: dragging ?? showsText)
        .padding(2)
        .background(Palette.chip, in: Control.shape)
        .simultaneousGesture(
            DragGesture()
                .updating($dragging) { value, state, _ in
                    state = isText(at: value.location.x)
                }
                .onEnded { showsText = isText(at: $0.location.x) }
        )
    }

    private func isText(at x: CGFloat) -> Bool {
        (x >= Self.segmentWidth + 2) == (direction == .leftToRight)
    }

    private func segment(_ title: LocalizedStringKey, systemImage: String, text: Bool) -> some View {
        Button { showsText = text } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(ActionLabelStyle())
                .font((dragging ?? showsText) == text ? Control.strong : Control.label)
                .foregroundStyle(Palette.ink)
                .frame(width: Self.segmentWidth, height: Control.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(showsText == text ? .isSelected : [])
    }
}
