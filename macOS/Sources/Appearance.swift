import AppKit
import RiverDesign

extension Appearance {
    @MainActor
    static var onApply: @MainActor (Appearance) -> Void = { _ in }

    static var saved: Appearance {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Appearance.init) ?? .system
    }

    @MainActor
    func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        Self.onApply(self)
    }

    @MainActor
    static func applySaved() {
        saved.apply()
    }
}
