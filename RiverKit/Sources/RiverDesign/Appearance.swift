import SwiftUI

public enum Appearance: String, CaseIterable, Identifiable, Sendable {
    public static let storageKey = "appearance"

    case system, light, dark

    public var id: Self { self }

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
