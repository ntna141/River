#if os(macOS)
import AppKit
public typealias PlatformColor = NSColor
public typealias PlatformFont = NSFont
#else
import UIKit
public typealias PlatformColor = UIColor
public typealias PlatformFont = UIFont
#endif
import SwiftUI

public enum Palette {
    public static let inkColor = dynamic(light: gray(0x11), dark: gray(0xFF))
    public static let grayColor = dynamic(light: rgb(0x6E, 0x6E, 0x73), dark: rgb(0x98, 0x98, 0x9D))
    public static let bodyColor = dynamic(light: rgb(0x2C, 0x2C, 0x2E), dark: rgb(0xD6, 0xD6, 0xD8))
    public static let chipColor = dynamic(light: gray(0x00, 0.055), dark: gray(0xFF, 0.07))
    public static let cardColor = dynamic(light: gray(0xFF), dark: rgb(0x1B, 0x1B, 0x1D))
    public static let lineColor = dynamic(light: gray(0x00, 0.07), dark: gray(0xFF, 0.09))
    public static let rimColor = dynamic(light: gray(0x00, 0.17), dark: gray(0xFF, 0.22))
    public static let badgeColor = dynamic(light: gray(0xFF), dark: rgb(0x2A, 0x2A, 0x2D))
    public static let dimColor = dynamic(light: .clear, dark: gray(0x00, 0.1))
    public static let pageColor = dynamic(light: gray(0xFF), dark: rgb(0x0B, 0x0B, 0x0C))

    public static let window = color(dynamic(light: rgb(0xF1, 0xF1, 0xF2), dark: rgb(0x09, 0x09, 0x0A)))
    public static let card = color(cardColor)
    public static let page = color(pageColor)
    public static let raised = color(dynamic(light: gray(0xFF), dark: rgb(0x1C, 0x1C, 0x1E)))
    public static let faint = color(dynamic(light: rgb(0xD1, 0xD1, 0xD6), dark: rgb(0x33, 0x33, 0x36)))
    public static let line = color(lineColor)
    public static let lift = color(dynamic(light: gray(0x00, 0.07), dark: .clear))
    public static let float = color(dynamic(light: gray(0x00, 0.12), dark: gray(0x00, 0.6)))
    public static let dim = color(dimColor)
    public static let ink = color(inkColor)
    public static let gray = color(grayColor)
    public static let body = color(bodyColor)
    public static let chip = color(chipColor)
    public static let well = color(dynamic(light: rgb(0xF1, 0xF1, 0xF2), dark: rgb(0x0F, 0x0F, 0x10)))
    public static let edge = color(dynamic(light: gray(0x00, 0.1), dark: gray(0xFF, 0.1)))
    public static let good = color(dynamic(light: rgb(0x30, 0xA4, 0x6C), dark: rgb(0x3D, 0xD6, 0x8C)))
    public static let danger = color(dynamic(light: rgb(0xDC, 0x3E, 0x42), dark: rgb(0xE5, 0x48, 0x4D)))
    public static let knob = color(dynamic(light: gray(0xFF), dark: gray(0xFF, 0.16)))
    public static let lit = color(dynamic(light: gray(0x00, 0.16), dark: gray(0xFF, 0.22)))
    public static let hover = color(dynamic(light: gray(0x00, 0.1), dark: gray(0xFF, 0.13)))

    private static func color(_ value: PlatformColor) -> Color {
        #if os(macOS)
        Color(nsColor: value)
        #else
        Color(uiColor: value)
        #endif
    }

    private static func dynamic(light: PlatformColor, dark: PlatformColor) -> PlatformColor {
        #if os(macOS)
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        #endif
    }

    private static func rgb(_ red: Int, _ green: Int, _ blue: Int, _ alpha: CGFloat = 1) -> PlatformColor {
        #if os(macOS)
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
        #else
        UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
        #endif
    }

    private static func gray(_ white: Int, _ alpha: CGFloat = 1) -> PlatformColor {
        rgb(white, white, white, alpha)
    }
}

public enum Control {
    public static let height: CGFloat = 28
    public static let small: CGFloat = 24
    public static let corner: CGFloat = 8
    public static let tight: CGFloat = 6
    public static let label = Font.system(size: 13)
    public static let strong = Font.system(size: 13, weight: .semibold)
    public static let symbol = Font.system(size: 13, weight: .medium)
    public static let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    public static let chip = RoundedRectangle(cornerRadius: tight, style: .continuous)
}

public enum Toolbar {
    #if os(macOS)
    public static let scale: CGFloat = 1.1
    #else
    public static let scale: CGFloat = 1
    #endif
    public static let buttonSize: CGFloat = 31 * scale
    public static let buttonCorner: CGFloat = 9 * scale
    public static let padding: CGFloat = 5 * scale
    public static let corner: CGFloat = 13 * scale
    public static let gap: CGFloat = 9 * scale
    public static let itemSpacing: CGFloat = 2 * scale
    public static let dividerHeight: CGFloat = 17 * scale
    public static let barHeight: CGFloat = buttonSize + padding * 2
    public static let labelSize: CGFloat = 14 * scale
    public static let label = Font.system(size: labelSize)
    public static let strong = Font.system(size: labelSize, weight: .semibold)
    public static let symbol = Font.system(size: labelSize, weight: .medium)
    public static let status = Font.system(size: 13 * scale)
    public static let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
}

extension EnvironmentValues {
    @Entry public var isToolbarBare = false
    @Entry public var isFloatingSolid = false
}

public struct Frost<Surface: Shape>: View {
    private static var opacity: Double { 0.6 }
    private let shape: Surface

    public init(_ shape: Surface = Rectangle()) {
        self.shape = shape
    }

    public var body: some View {
        shape
            .fill(.thinMaterial)
            .overlay(shape.fill(Palette.raised.opacity(Self.opacity)))
    }
}

private struct Floating<Surface: InsettableShape>: ViewModifier {
    private static var radius: CGFloat { 12 }
    private static var drop: CGFloat { 5 }
    let shape: Surface
    @Environment(\.isFloatingSolid) private var isSolid

    func body(content: Content) -> some View {
        if isSolid {
            content.surface(shape, radius: Self.radius, y: Self.drop)
        } else {
            content
                .background {
                    ZStack {
                        shape
                            .fill(.black)
                            .shadow(color: Palette.float, radius: Self.radius, y: Self.drop)
                            .mask {
                                Rectangle()
                                    .padding(-4 * Self.radius)
                                    .overlay(shape.blendMode(.destinationOut))
                                    .compositingGroup()
                            }
                        Frost(shape)
                    }
                }
                .overlay(shape.strokeBorder(Palette.line).allowsHitTesting(false))
        }
    }
}

private struct ToolbarGroup: ViewModifier {
    @Environment(\.isToolbarBare) private var isBare

    func body(content: Content) -> some View {
        if isBare {
            content.padding(Toolbar.padding)
        } else {
            content.padding(Toolbar.padding).floating()
        }
    }
}

public struct MorphingBar<Key: Hashable, Content: View>: View {
    private let key: Key
    private let content: Content

    public init(_ key: Key, @ViewBuilder content: () -> Content) {
        self.key = key
        self.content = content()
    }

    public var body: some View {
        ShownSize(shown: key.hashValue) {
            content
                .layoutValue(key: ShownKey.self, value: key.hashValue)
                .transition(.crossfade)
                .id(key)
        }
        .environment(\.isToolbarBare, true)
        .clipShape(Toolbar.shape)
        .floating()
        .animation(.bar, value: key)
    }
}

private struct ShownKey: LayoutValueKey {
    static let defaultValue: Int? = nil
}

private struct ShownSize: Layout {
    let shown: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let current = subviews.first { $0[ShownKey.self] == shown } ?? subviews.last
        return current?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let fits = subview[ShownKey.self] == shown ? ProposedViewSize(bounds.size) : .unspecified
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: fits)
        }
    }
}

extension AnyTransition {
    public static var crossfade: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.08)),
            removal: .opacity.animation(.easeOut(duration: 0.1))
        )
    }

    public static var leave: AnyTransition { .opacity.animation(.easeOut(duration: 0.08)) }

    public static func bar(from anchor: UnitPoint = .bottom) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: anchor)), removal: .leave)
    }
}

extension Animation {
    public static var bar: Animation { .smooth(duration: 0.3) }
}

public struct ActionLabelStyle: LabelStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
                .font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

public struct Hovering<Content: View>: View {
    @ViewBuilder public let content: (_ isHovered: Bool, _ isEnabled: Bool) -> Content
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    public init(@ViewBuilder content: @escaping (_ isHovered: Bool, _ isEnabled: Bool) -> Content) {
        self.content = content
    }

    public var body: some View {
        content(isHovered && isEnabled, isEnabled)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

public struct ActionButtonStyle: ButtonStyle {
    public enum Tone: Sendable {
        case raised, quiet
    }

    public var tone = Tone.raised

    public init(tone: Tone = .raised) {
        self.tone = tone
    }

    public func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, isEnabled in
            configuration.label
                .labelStyle(ActionLabelStyle())
                .font(Control.strong)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(ink(isHovered: isHovered, isEnabled: isEnabled))
                .padding(.horizontal, tone == .raised ? 12 : 9)
                .frame(height: Control.height)
                .background(face(isHovered: isHovered, isEnabled: isEnabled))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Control.shape)
        }
    }

    private func ink(isHovered: Bool, isEnabled: Bool) -> Color {
        guard isEnabled else { return Palette.gray.opacity(0.55) }
        switch tone {
        case .raised: return isHovered ? Palette.ink : Palette.body
        case .quiet: return isHovered ? Palette.ink : Palette.gray
        }
    }

    private func face(isHovered: Bool, isEnabled: Bool) -> some View {
        Control.shape
            .fill(tone == .raised ? isHovered ? Palette.hover : Palette.chip : isHovered ? Palette.chip : .clear)
    }
}

public struct IconButtonStyle: ButtonStyle {
    public var isFilled = true
    public var size: CGFloat = Control.height
    public var font: Font = Control.symbol
    public var corner: CGFloat = Control.corner
    public var isWide = false
    public var isOn = false

    public init(
        isFilled: Bool = true, size: CGFloat = Control.height, font: Font = Control.symbol, corner: CGFloat = Control.corner,
        isWide: Bool = false, isOn: Bool = false
    ) {
        self.isFilled = isFilled
        self.size = size
        self.font = font
        self.corner = corner
        self.isWide = isWide
        self.isOn = isOn
    }

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Hovering { isHovered, _ in
            configuration.label
                .labelStyle(.iconOnly)
                .font(font)
                .foregroundStyle(isHovered || isOn ? Palette.ink : Palette.body)
                .lineLimit(1)
                .fixedSize(horizontal: isWide, vertical: false)
                .padding(.horizontal, isWide ? 11 : 0)
                .frame(width: isWide ? nil : size, height: size)
                .background(isOn ? Palette.lit : isHovered ? Palette.hover : isFilled ? Palette.chip : .clear, in: shape)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(shape)
        }
    }
}

public struct TabButtonStyle: ButtonStyle {
    public var isOn: Bool
    public var isGlyph = false

    public init(isOn: Bool, isGlyph: Bool = false) {
        self.isOn = isOn
        self.isGlyph = isGlyph
    }

    public func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .font(Control.strong)
                .foregroundStyle(isOn || isHovered ? Palette.ink : Palette.gray)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, isGlyph ? 0 : 11)
                .frame(width: isGlyph ? Control.height : nil, height: Control.height)
                .background(isOn || (isGlyph && isHovered) ? Palette.chip : .clear, in: Control.shape)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
        }
    }
}

public struct ProminentButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, isEnabled in
            configuration.label
                .labelStyle(ActionLabelStyle())
                .font(Control.strong)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isEnabled ? Palette.page : Palette.gray)
                .padding(.horizontal, 12)
                .frame(height: Control.height)
                .background(isEnabled ? Palette.ink.opacity(isHovered ? 0.85 : 1) : Palette.chip, in: Control.shape)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Control.shape)
        }
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    public static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}

public struct DestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .font(Control.strong)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: Control.height)
                .background(Palette.danger.opacity(isHovered ? 0.9 : 1), in: Control.shape)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Control.shape)
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    public static var raised: ActionButtonStyle { ActionButtonStyle(tone: .raised) }

    public static var quiet: ActionButtonStyle { ActionButtonStyle(tone: .quiet) }
}

extension ButtonStyle where Self == DestructiveButtonStyle {
    public static var destructive: DestructiveButtonStyle { DestructiveButtonStyle() }
}

extension ButtonStyle where Self == IconButtonStyle {
    public static var icon: IconButtonStyle { IconButtonStyle() }

    public static func icon(isOn: Bool) -> IconButtonStyle { IconButtonStyle(isOn: isOn) }

    public static func icon(
        isFilled: Bool, size: CGFloat = Control.height, font: Font = Control.symbol, corner: CGFloat = Control.corner,
        isWide: Bool = false
    ) -> IconButtonStyle {
        IconButtonStyle(isFilled: isFilled, size: size, font: font, corner: corner, isWide: isWide)
    }
}

extension ButtonStyle where Self == TabButtonStyle {
    public static func tab(isOn: Bool) -> TabButtonStyle { TabButtonStyle(isOn: isOn) }

    public static var tabGlyph: TabButtonStyle { TabButtonStyle(isOn: false, isGlyph: true) }
}

extension View {
    public func surface(
        _ shape: some InsettableShape, fill: Color = Palette.raised, line: Color = Palette.line, shadow: Color = Palette.float,
        radius: CGFloat, y: CGFloat
    ) -> some View {
        background {
            shape
                .fill(fill)
                .shadow(color: shadow, radius: radius, y: y)
        }
        .overlay(shape.strokeBorder(line))
    }

    public func floating(in shape: some InsettableShape = Toolbar.shape) -> some View {
        modifier(Floating(shape: shape))
    }

    public func frostedPopover() -> some View {
        presentationBackground { Frost() }
    }

    public func toolbarGroup() -> some View {
        modifier(ToolbarGroup())
    }

    public func plainTextInput(autocorrection: Bool = false) -> some View {
        textFieldStyle(.plain)
            .focusEffectDisabled()
            .autocorrectionDisabled(!autocorrection)
            .textContentType(nil)
            .writingToolsBehavior(.disabled)
    }
}
