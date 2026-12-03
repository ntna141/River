import SwiftUI

public struct Segments<Value: Hashable>: View {
    public let options: [(value: Value, title: String)]
    @Binding public var selection: Value

    public init(options: [(value: Value, title: String)], selection: Binding<Value>) {
        self.options = options
        _selection = selection
    }

    public var body: some View {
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
                        #if os(macOS)
                        Control.chip
                            .fill(Palette.knob)
                            .shadow(color: Palette.lift, radius: 2, y: 1)
                        #else
                        Control.chip
                            .fill(Palette.knob)
                        #endif
                    }
                }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(.rect)
        }
    }
}

public struct SoftButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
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
    public static var soft: SoftButtonStyle { SoftButtonStyle() }
}

public struct Chip: View {
    public let text: String
    public var symbol: String?

    public init(text: String, symbol: String? = nil) {
        self.text = text
        self.symbol = symbol
    }

    public var body: some View {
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

public struct ToolButton: View {
    private enum Glyph {
        case symbol(String), letter(String)
    }

    private let glyph: Glyph
    private let help: String
    private let weight: Font.Weight
    private let isActive: Bool
    private let action: () -> Void

    public init(symbol: String, help: String, weight: Font.Weight = .medium, isActive: Bool = false, action: @escaping () -> Void) {
        glyph = .symbol(symbol)
        self.help = help
        self.weight = weight
        self.isActive = isActive
        self.action = action
    }

    public init(letter: String, help: String, weight: Font.Weight = .medium, isActive: Bool = false, action: @escaping () -> Void) {
        glyph = .letter(letter)
        self.help = help
        self.weight = weight
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Group {
                switch glyph {
                case .symbol(let name): Image(systemName: name)
                case .letter(let letter): Text(letter)
                }
            }
            .fontWeight(weight)
        }
        .buttonStyle(.icon(isFilled: isActive, size: Toolbar.buttonSize, font: Toolbar.symbol, corner: Toolbar.buttonCorner))
        .help(help)
        .accessibilityLabel(help)
    }
}

public struct BarDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(Palette.faint)
            .frame(width: 1, height: Toolbar.dividerHeight)
            .padding(.horizontal, 5)
    }
}

public struct NewNoteCard: View {
    public let create: () -> Void

    public init(create: @escaping () -> Void) {
        self.create = create
    }

    public var body: some View {
        Button(action: create) {
            VStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .light))
                Text("New note")
                    .font(.system(size: 13, weight: .semibold))
                    .kerning(-0.13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(NewNoteButtonStyle())
        .accessibilityLabel("New note")
    }
}

private struct NewNoteButtonStyle: ButtonStyle {
    private static let shape = RoundedRectangle(cornerRadius: 14)
    private static let dash = StrokeStyle(lineWidth: 1.5, dash: [6, 5])

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .foregroundStyle(isHovered ? Palette.ink : Palette.gray)
                .background(isHovered ? Palette.chip : .clear, in: Self.shape)
                .overlay(Self.shape.strokeBorder(isHovered ? Palette.gray : Palette.faint, style: Self.dash))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Self.shape)
        }
    }
}

public struct TagLine: View {
    public let tags: [String]
    public let picked: String?
    public let pick: (String) -> Void

    public init(tags: [String], picked: String?, pick: @escaping (String) -> Void) {
        self.tags = tags
        self.picked = picked
        self.pick = pick
    }

    public var body: some View {
        FittingRow(spacing: 10) {
            ForEach(Array(tags.enumerated()), id: \.element) { place, tag in
                Button(place == 0 ? tag : "#\(tag)") { pick(tag) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tag == picked ? Palette.ink : Palette.gray)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}
