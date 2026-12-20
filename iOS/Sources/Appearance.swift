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
    func docked(draggable: Bool = true) -> some View {
        modifier(Docked(draggable: draggable))
    }
}

private struct Docked: ViewModifier {
    private static let keyboardGap: CGFloat = 8
    let draggable: Bool
    @State private var isKeyboardUp = false

    private var rest: CGFloat {
        let inset = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.bottom ?? 0
        return inset > 0 ? 22 - inset : 12
    }

    func body(content: Content) -> some View {
        Group {
            if draggable {
                content.modifier(KeyboardDrag(gap: isKeyboardUp ? Self.keyboardGap : nil))
            } else {
                content
            }
        }
        .padding(.bottom, isKeyboardUp ? Self.keyboardGap : rest)
        .animation(.easeOut(duration: 0.25), value: isKeyboardUp)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardUp = false
        }
    }
}

private struct KeyboardDrag: ViewModifier {
    let gap: CGFloat?
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .visualEffect { effect, geometry in
                    effect.offset(y: -geometry.frame(in: .scrollView(axis: .vertical)).minY)
                }
        }
        .frame(height: height)
        .scrollClipDisabled()
        .scrollBounceBehavior(gap == nil ? .basedOnSize : .always)
        .scrollDismissesKeyboard(.interactively)
        .background {
            if let gap {
                KeyboardDismissArea(padding: height + gap)
            }
        }
    }
}

private struct KeyboardDismissArea: UIViewControllerRepresentable {
    let padding: CGFloat

    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.padding = padding
    }

    final class Controller: UIViewController {
        var padding: CGFloat = 0 {
            didSet { parent?.view.keyboardLayoutGuide.keyboardDismissPadding = padding }
        }

        override func willMove(toParent parent: UIViewController?) {
            if parent == nil {
                self.parent?.view.keyboardLayoutGuide.keyboardDismissPadding = 0
            }
            super.willMove(toParent: parent)
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            parent?.view.keyboardLayoutGuide.keyboardDismissPadding = padding
        }
    }
}
