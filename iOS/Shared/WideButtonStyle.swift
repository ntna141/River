import RiverDesign
import SwiftUI

struct WideButtonStyle: ButtonStyle {
    enum Tone {
        case raised, filled, plain
    }

    var tone = Tone.raised

    func makeBody(configuration: Configuration) -> some View {
        Hovering { _, isEnabled in
            configuration.label
                .labelStyle(ActionLabelStyle())
                .font(Toolbar.strong)
                .lineLimit(1)
                .foregroundStyle(ink(isEnabled: isEnabled))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background { face(isEnabled: isEnabled) }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Toolbar.shape)
        }
    }

    private func ink(isEnabled: Bool) -> Color {
        switch tone {
        case .raised: isEnabled ? Palette.ink : Palette.gray
        case .filled: isEnabled ? Palette.raised : Palette.gray
        case .plain: isEnabled ? Palette.gray : Palette.gray.opacity(0.55)
        }
    }

    @ViewBuilder private func face(isEnabled: Bool) -> some View {
        switch tone {
        case .raised where isEnabled:
            Toolbar.shape
                .fill(Palette.raised)
                .shadow(color: Palette.lift, radius: 3, y: 1)
            Toolbar.shape
                .strokeBorder(Palette.edge)
        case .filled where isEnabled:
            Toolbar.shape
                .fill(Palette.ink)
        case .raised, .filled:
            Toolbar.shape
                .fill(Palette.chip)
        case .plain:
            EmptyView()
        }
    }
}
