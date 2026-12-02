import SwiftUI

struct Segments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                Button(option.title) { selection = option.value }
                    .buttonStyle(Segment(isOn: selection == option.value))
            }
        }
        .padding(2)
        .background(Palette.chip, in: Control.shape)
    }

    private struct Segment: ButtonStyle {
        let isOn: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(Control.strong)
                .foregroundStyle(isOn ? Palette.ink : Palette.gray)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: Control.small)
                .background {
                    if isOn {
                        Control.chip
                            .fill(Palette.knob)
                            .shadow(color: Palette.lift, radius: 2, y: 1)
                    }
                }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(.rect)
        }
    }
}

struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .labelStyle(CompactLabelStyle())
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                .padding(.horizontal, 11)
                .frame(height: Control.height)
                .background(isHovered ? Palette.chip : .clear, in: Control.shape)
                .surface(Control.shape, line: Palette.edge, shadow: Palette.lift, radius: 3, y: 1)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Control.shape)
        }
    }

    private struct CompactLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) {
                configuration.icon
                    .font(.system(size: 11, weight: .medium))
                configuration.title
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: SoftButtonStyle { SoftButtonStyle() }
}

struct Chip: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.good)
            }
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Palette.gray)
        .padding(.horizontal, 9)
        .frame(height: Control.small)
        .background(Palette.chip, in: Control.chip)
    }
}

struct ToolButton: View {
    private enum Glyph {
        case symbol(String), letter(String)
    }

    private let glyph: Glyph
    private let help: String
    private let weight: Font.Weight
    private let isActive: Bool
    private let action: () -> Void

    init(symbol: String, help: String, weight: Font.Weight = .medium, isActive: Bool = false, action: @escaping () -> Void) {
        glyph = .symbol(symbol)
        self.help = help
        self.weight = weight
        self.isActive = isActive
        self.action = action
    }

    init(letter: String, help: String, weight: Font.Weight = .medium, isActive: Bool = false, action: @escaping () -> Void) {
        glyph = .letter(letter)
        self.help = help
        self.weight = weight
        self.isActive = isActive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                switch glyph {
                case .symbol(let name): Image(systemName: name)
                case .letter(let letter): Text(letter)
                }
            }
            .fontWeight(weight)
        }
        .buttonStyle(.icon(isFilled: isActive))
        .help(help)
        .accessibilityLabel(help)
    }
}

struct BarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.faint)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 4)
    }
}
