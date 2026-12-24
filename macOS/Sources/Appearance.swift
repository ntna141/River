import AppKit
import RiverMacCapture

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    @MainActor
    static var onApply: @MainActor (Appearance) -> Void = { _ in }

    static var saved: Appearance {
        UserDefaults.standard.string(forKey: PreferenceKey.appearance).flatMap(Appearance.init) ?? .system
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
