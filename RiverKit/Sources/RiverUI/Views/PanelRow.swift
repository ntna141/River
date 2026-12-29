import RiverDesign
import SwiftUI

struct PanelRow: View {
    #if os(macOS)
    static let height: CGFloat = 36
    static let fontSize: CGFloat = 14
    #else
    static let height: CGFloat = 48
    static let fontSize: CGFloat = 16
    #endif

    let title: String
    let symbol: String
    var hint: String?
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: Self.fontSize, weight: .medium))
                    .foregroundStyle(isDestructive ? Palette.danger : Palette.gray)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: Self.fontSize, weight: .medium))
                    .foregroundStyle(isDestructive ? Palette.danger : Palette.ink)
                Spacer(minLength: 8)
                #if os(macOS)
                if let hint {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                }
                #endif
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityLabel(title)
    }
}

private struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .frame(maxWidth: .infinity, minHeight: PanelRow.height, maxHeight: PanelRow.height)
                .background(isHovered || configuration.isPressed ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
        }
    }
}
