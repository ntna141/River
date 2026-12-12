import SwiftUI
import UIKit

enum Appearance: String, CaseIterable, Identifiable {
    static let storageKey = "appearance"

    case system, light, dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum LibraryLayout: Int, CaseIterable, Identifiable {
    static let storageKey = "libraryLayout"

    case list = 1, grid = 2

    var id: Self { self }

    var title: String {
        switch self {
        case .list: "List"
        case .grid: "Grid"
        }
    }

    var columns: Int { rawValue }
}

extension View {
    func docked() -> some View {
        modifier(Docked())
    }
}

private struct Docked: ViewModifier {
    @State private var isKeyboardUp = false

    private var rest: CGFloat {
        let inset = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.bottom ?? 0
        return inset > 0 ? 22 - inset : 12
    }

    func body(content: Content) -> some View {
        content
            .padding(.bottom, isKeyboardUp ? 8 : rest)
            .animation(.easeOut(duration: 0.25), value: isKeyboardUp)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardUp = false
            }
    }
}
