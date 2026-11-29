import AppKit
import SwiftUI

@MainActor
enum Palette {
    static let inkColor = dynamic(light: gray(0x11), dark: gray(0xFF))
    static let grayColor = dynamic(light: rgb(0x8E, 0x8E, 0x93), dark: rgb(0x8B, 0x8B, 0x90))
    static let bodyColor = dynamic(light: rgb(0x2C, 0x2C, 0x2E), dark: rgb(0xD6, 0xD6, 0xD8))
    static let chipColor = dynamic(light: gray(0x00, 0.055), dark: gray(0xFF, 0.07))

    static let window = Color(nsColor: dynamic(light: rgb(0xF1, 0xF1, 0xF2), dark: rgb(0x09, 0x09, 0x0A)))
    static let card = Color(nsColor: dynamic(light: gray(0xFF), dark: rgb(0x1B, 0x1B, 0x1D)))
    static let page = Color(nsColor: dynamic(light: gray(0xFF), dark: rgb(0x0B, 0x0B, 0x0C)))
    static let raised = Color(nsColor: dynamic(light: gray(0xFF), dark: rgb(0x1C, 0x1C, 0x1E)))
    static let faint = Color(nsColor: dynamic(light: rgb(0xD1, 0xD1, 0xD6), dark: rgb(0x33, 0x33, 0x36)))
    static let line = Color(nsColor: dynamic(light: gray(0x00, 0.07), dark: gray(0xFF, 0.09)))
    static let lift = Color(nsColor: dynamic(light: gray(0x00, 0.07), dark: .clear))
    static let float = Color(nsColor: dynamic(light: gray(0x00, 0.12), dark: gray(0x00, 0.6)))
    static let dim = Color(nsColor: dynamic(light: .clear, dark: gray(0x00, 0.1)))
    static let ink = Color(nsColor: inkColor)
    static let gray = Color(nsColor: grayColor)
    static let body = Color(nsColor: bodyColor)
    static let chip = Color(nsColor: chipColor)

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

struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(isEnabled ? 1 : 0.15), in: .rect(cornerRadius: 9))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

struct QuietButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }

    static func quiet(isOn: Bool) -> QuietButtonStyle { QuietButtonStyle(isOn: isOn) }
}
