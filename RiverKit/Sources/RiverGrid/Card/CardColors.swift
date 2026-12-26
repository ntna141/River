import CoreGraphics
import RiverDesign
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
struct CardColors {
    let card: CGColor
    let cardClear: CGColor
    let line: CGColor
    let chip: CGColor
    let dim: CGColor
    let rim: CGColor
    let ink: PlatformColor
    let gray: PlatformColor
    let body: PlatformColor

    private static let light = CardColors(isDark: false)
    private static let dark = CardColors(isDark: true)

    static func forMode(isDark: Bool) -> CardColors {
        isDark ? dark : light
    }

    private init(isDark: Bool) {
        let card = Palette.cardColor.resolved(isDark: isDark)
        self.card = card.cgColor
        cardClear = card.withAlphaComponent(0).cgColor
        line = Palette.lineColor.resolved(isDark: isDark).cgColor
        chip = Palette.chipColor.resolved(isDark: isDark).cgColor
        dim = Palette.dimColor.resolved(isDark: isDark).cgColor
        rim = Palette.rimColor.resolved(isDark: isDark).cgColor
        ink = Palette.inkColor.resolved(isDark: isDark)
        gray = Palette.grayColor.resolved(isDark: isDark)
        body = Palette.bodyColor.resolved(isDark: isDark)
    }
}

extension PlatformColor {
    func resolved(isDark: Bool) -> PlatformColor {
        #if os(macOS)
        var found: NSColor?
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            found = usingColorSpace(.sRGB)
        }
        return found ?? self
        #else
        resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
        #endif
    }
}
