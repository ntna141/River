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

public struct SoftButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, isEnabled in
            configuration.label
                .labelStyle(CompactLabelStyle())
                .font(Control.symbol)
                .foregroundStyle(isEnabled ? isHovered ? Palette.ink : Palette.body : Palette.gray.opacity(0.55))
                .padding(.leading, 9)
                .padding(.trailing, 11)
                .frame(height: Control.height)
                .background(isHovered ? Palette.hover : Palette.chip, in: Control.shape)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Control.shape)
        }
    }

    private struct CompactLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon
                    .font(.system(size: 12, weight: .semibold))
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

public struct ToolbarIcon: View {
    private let name: String

    public init(_ name: String) {
        self.name = name
    }

    public var body: some View {
        #if os(macOS)
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .frame(width: 20 * Toolbar.scale, height: 15 * Toolbar.scale)
        #else
        Image(systemName: name)
        #endif
    }
}

public struct ToolButton: View {
    private enum Glyph {
        case symbol(String), letter(String), title(String)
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

    public init(title: String, help: String, weight: Font.Weight = .medium, isActive: Bool = false, action: @escaping () -> Void) {
        glyph = .title(title)
        self.help = help
        self.weight = weight
        self.isActive = isActive
        self.action = action
    }

    private var isWide: Bool {
        if case .title = glyph { true } else { false }
    }

    public var body: some View {
        Button(action: action) {
            Group {
                switch glyph {
                case .symbol(let name): ToolbarIcon(name)
                case .letter(let letter):
                    Text(letter)
                        #if os(macOS)
                        .font(.system(size: 18 * Toolbar.scale))
                        #endif
                case .title(let title): Text(title)
                }
            }
            .fontWeight(weight)
        }
        .buttonStyle(.icon(isFilled: isActive, size: Toolbar.buttonSize, font: Toolbar.symbol, corner: Toolbar.buttonCorner, isWide: isWide))
        .help(help)
        .accessibilityLabel(help)
    }
}

public struct SearchGroup<Field: View, Status: View>: View {
    private let focus: () -> Void
    private let field: Field
    private let status: Status

    public init(focus: @escaping () -> Void, @ViewBuilder field: () -> Field, @ViewBuilder status: () -> Status) {
        self.focus = focus
        self.field = field()
        self.status = status()
    }

    public var body: some View {
        HStack(spacing: Toolbar.itemSpacing) {
            ToolbarIcon("magnifyingglass")
                .font(Toolbar.symbol)
                .foregroundStyle(Palette.gray)
                .frame(width: Toolbar.buttonSize, height: Toolbar.buttonSize)
                .contentShape(.rect)
                .onTapGesture(perform: focus)
            field
                .frame(minWidth: 130, idealWidth: 238 * Toolbar.scale, maxWidth: 238 * Toolbar.scale)
                .frame(height: Toolbar.buttonSize)
            status
                .font(Toolbar.status)
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
                .padding(.trailing, 11 * Toolbar.scale)
        }
        .toolbarGroup()
    }
}

public enum SearchReadiness: Equatable, Sendable {
    case ready
    case preparing
    case downloading(Double)
    case failed
}

public struct SearchStatus: View {
    private let readiness: SearchReadiness
    private let count: Int?
    private let retry: () -> Void

    public init(readiness: SearchReadiness, count: Int?, retry: @escaping () -> Void) {
        self.readiness = readiness
        self.count = count
        self.retry = retry
    }

    public var body: some View {
        switch readiness {
        case .ready:
            if let count {
                Text("\(count)")
                    .monospacedDigit()
                    .fixedSize()
            }
        case .preparing:
            ViewThatFits(in: .horizontal) {
                Text("Preparing search")
                Text("Preparing")
            }
        case .downloading(let fraction):
            let percent = Int(fraction * 100)
            ViewThatFits(in: .horizontal) {
                Text("Downloading the search model \(percent)%")
                Text("\(percent)%")
                    .help("Downloading the search model")
            }
        case .failed:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text("Search by meaning is unavailable")
                    Button("Try again", systemImage: "arrow.clockwise", action: retry)
                        .buttonStyle(.quiet)
                }
                ToolButton(symbol: "arrow.clockwise", help: "Search by meaning is unavailable. Try again", action: retry)
            }
        }
    }
}

public struct SectionTitle: View {
    private let title: String
    private let count: Int
    private let isLoading: Bool

    public init(_ title: String, count: Int = 0, isLoading: Bool = false) {
        self.title = title
        self.count = count
        self.isLoading = isLoading
    }

    public var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
            if isLoading {
                ProgressView()
                    .controlSize(.mini)
            } else if count > 0 {
                Text("\(count)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.gray)
            }
        }
    }
}

public struct BarDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(Palette.faint)
            .frame(width: 1, height: Toolbar.dividerHeight)
            .padding(.horizontal, Toolbar.padding)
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

public struct MoreCard: View {
    public let title: String
    public let open: () -> Void

    public init(title: String, open: @escaping () -> Void) {
        self.title = title
        self.open = open
    }

    public var body: some View {
        Button(action: open) {
            VStack(spacing: 10) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 22, weight: .light))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .kerning(-0.13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(NewNoteButtonStyle())
        .accessibilityLabel(title)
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
