import AppKit
import SwiftUI

enum Palette {
    static let inkColor = dynamic(light: gray(0x11), dark: gray(0xFF))
    static let grayColor = dynamic(light: rgb(0x6E, 0x6E, 0x73), dark: rgb(0x98, 0x98, 0x9D))
    static let bodyColor = dynamic(light: rgb(0x2C, 0x2C, 0x2E), dark: rgb(0xD6, 0xD6, 0xD8))
    static let chipColor = dynamic(light: gray(0x00, 0.055), dark: gray(0xFF, 0.07))
    static let cardColor = dynamic(light: gray(0xFF), dark: rgb(0x1B, 0x1B, 0x1D))
    static let lineColor = dynamic(light: gray(0x00, 0.07), dark: gray(0xFF, 0.09))
    static let rimColor = dynamic(light: gray(0x00, 0.17), dark: gray(0xFF, 0.22))
    static let badgeColor = dynamic(light: gray(0xFF), dark: rgb(0x2A, 0x2A, 0x2D))
    static let dimColor = dynamic(light: .clear, dark: gray(0x00, 0.1))
    static let pageColor = dynamic(light: gray(0xFF), dark: rgb(0x0B, 0x0B, 0x0C))

    static let window = Color(nsColor: dynamic(light: rgb(0xF1, 0xF1, 0xF2), dark: rgb(0x09, 0x09, 0x0A)))
    static let card = Color(nsColor: cardColor)
    static let page = Color(nsColor: pageColor)
    static let raised = Color(nsColor: dynamic(light: gray(0xFF), dark: rgb(0x1C, 0x1C, 0x1E)))
    static let faint = Color(nsColor: dynamic(light: rgb(0xD1, 0xD1, 0xD6), dark: rgb(0x33, 0x33, 0x36)))
    static let line = Color(nsColor: lineColor)
    static let lift = Color(nsColor: dynamic(light: gray(0x00, 0.07), dark: .clear))
    static let float = Color(nsColor: dynamic(light: gray(0x00, 0.12), dark: gray(0x00, 0.6)))
    static let dim = Color(nsColor: dimColor)
    static let ink = Color(nsColor: inkColor)
    static let gray = Color(nsColor: grayColor)
    static let body = Color(nsColor: bodyColor)
    static let chip = Color(nsColor: chipColor)
    static let well = Color(nsColor: dynamic(light: rgb(0xF1, 0xF1, 0xF2), dark: rgb(0x0F, 0x0F, 0x10)))
    static let edge = Color(nsColor: dynamic(light: gray(0x00, 0.1), dark: gray(0xFF, 0.1)))
    static let good = Color(nsColor: dynamic(light: rgb(0x30, 0xA4, 0x6C), dark: rgb(0x3D, 0xD6, 0x8C)))
    static let danger = Color(nsColor: dynamic(light: rgb(0xDC, 0x3E, 0x42), dark: rgb(0xE5, 0x48, 0x4D)))
    static let knob = Color(nsColor: dynamic(light: gray(0xFF), dark: gray(0xFF, 0.16)))
    static let hover = Color(nsColor: dynamic(light: gray(0x00, 0.1), dark: gray(0xFF, 0.13)))

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    private static func rgb(_ red: Int, _ green: Int, _ blue: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
    }

    private static func gray(_ white: Int, _ alpha: CGFloat = 1) -> NSColor {
        rgb(white, white, white, alpha)
    }
}

enum Control {
    static let height: CGFloat = 28
    static let small: CGFloat = 24
    static let corner: CGFloat = 8
    static let tight: CGFloat = 6
    static let label = Font.system(size: 13)
    static let strong = Font.system(size: 13, weight: .semibold)
    static let symbol = Font.system(size: 13, weight: .medium)
    static let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    static let chip = RoundedRectangle(cornerRadius: tight, style: .continuous)
}

struct ActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
                .font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

struct Hovering<Content: View>: View {
    @ViewBuilder let content: (_ isHovered: Bool, _ isEnabled: Bool) -> Content
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        content(isHovered && isEnabled, isEnabled)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

struct ActionButtonStyle: ButtonStyle {
    enum Tone {
        case raised, quiet
    }

    var tone = Tone.raised

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, isEnabled in
            configuration.label
                .labelStyle(ActionLabelStyle())
                .font(Control.strong)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(ink(isHovered: isHovered, isEnabled: isEnabled))
                .padding(.horizontal, tone == .raised ? 12 : 9)
                .frame(height: Control.height)
                .background { face(isHovered: isHovered, isEnabled: isEnabled) }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Control.shape)
        }
    }

    private func ink(isHovered: Bool, isEnabled: Bool) -> Color {
        guard isEnabled else { return Palette.gray.opacity(tone == .raised ? 1 : 0.55) }
        switch tone {
        case .raised: return isHovered ? Palette.ink : Palette.body
        case .quiet: return isHovered ? Palette.ink : Palette.gray
        }
    }

    @ViewBuilder private func face(isHovered: Bool, isEnabled: Bool) -> some View {
        switch tone {
        case .raised where isEnabled:
            Control.shape
                .fill(Palette.raised)
                .shadow(color: Palette.lift, radius: 3, y: 1)
            Control.shape
                .fill(isHovered ? Palette.chip : .clear)
            Control.shape
                .strokeBorder(Palette.edge)
        case .raised:
            Control.shape
                .fill(Palette.chip)
        case .quiet:
            Control.shape
                .fill(isHovered ? Palette.chip : .clear)
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    var isFilled = true

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .labelStyle(.iconOnly)
                .font(Control.symbol)
                .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                .frame(width: Control.height, height: Control.height)
                .background(isHovered ? Palette.hover : isFilled ? Palette.chip : .clear, in: Control.shape)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Control.shape)
        }
    }
}

struct TabButtonStyle: ButtonStyle {
    var isOn: Bool
    var isGlyph = false

    func makeBody(configuration: Configuration) -> some View {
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

struct DestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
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
    static var raised: ActionButtonStyle { ActionButtonStyle(tone: .raised) }

    static var quiet: ActionButtonStyle { ActionButtonStyle(tone: .quiet) }
}

extension ButtonStyle where Self == DestructiveButtonStyle {
    static var destructive: DestructiveButtonStyle { DestructiveButtonStyle() }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }

    static func icon(isFilled: Bool) -> IconButtonStyle { IconButtonStyle(isFilled: isFilled) }
}

extension ButtonStyle where Self == TabButtonStyle {
    static func tab(isOn: Bool) -> TabButtonStyle { TabButtonStyle(isOn: isOn) }

    static var tabGlyph: TabButtonStyle { TabButtonStyle(isOn: false, isGlyph: true) }
}

extension View {
    func surface(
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

    func floating() -> some View {
        surface(RoundedRectangle(cornerRadius: 12, style: .continuous), radius: 12, y: 5)
    }
}
