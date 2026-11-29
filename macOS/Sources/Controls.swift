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

struct IconSwitch<Value: Hashable>: View {
    let options: [(value: Value, symbol: String, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Button(option.title, systemImage: option.symbol) { selection = option.value }
                    .buttonStyle(Item(isOn: selection == option.value))
                    .help(option.title)
                    .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(3)
        .surface(RoundedRectangle(cornerRadius: 9, style: .continuous), line: Palette.edge, shadow: Palette.lift, radius: 3, y: 1)
    }

    private struct Item: ButtonStyle {
        let isOn: Bool

        func makeBody(configuration: Configuration) -> some View {
            Hovering { isHovered, _ in
                configuration.label
                    .labelStyle(.iconOnly)
                    .font(Control.symbol)
                    .foregroundStyle(isOn || isHovered ? Palette.ink : Palette.gray)
                    .frame(width: 34, height: Control.small)
                    .background(isOn ? Palette.chip : .clear, in: Control.chip)
                    .opacity(configuration.isPressed ? 0.6 : 1)
                    .contentShape(.rect)
            }
        }
    }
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
    private let action: () -> Void

    init(symbol: String, help: String, weight: Font.Weight = .medium, action: @escaping () -> Void) {
        glyph = .symbol(symbol)
        self.help = help
        self.weight = weight
        self.action = action
    }

    init(letter: String, help: String, weight: Font.Weight = .medium, action: @escaping () -> Void) {
        glyph = .letter(letter)
        self.help = help
        self.weight = weight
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
        .buttonStyle(.icon(isFilled: false))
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
