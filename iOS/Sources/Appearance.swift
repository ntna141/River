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
    func docked(
        draggable: Bool = true, collapsedWidth: CGFloat? = nil, @ViewBuilder above: () -> some View = { EmptyView() }
    ) -> some View {
        modifier(Docked(draggable: draggable, collapsedWidth: collapsedWidth, above: above()))
    }
}

private struct Docked<Above: View>: ViewModifier {
    private static var keyboardGap: CGFloat { 8 }
    let draggable: Bool
    let collapsedWidth: CGFloat?
    let above: Above
    @State private var keyboardHeight: CGFloat = 0
    @State private var isKeyboardShown = false

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
    }

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let rest: CGFloat = (window?.safeAreaInsets.bottom ?? 0) > 0 ? 22 : 12
            let covered = max(0, (window?.bounds.maxY ?? 0) - geometry.frame(in: .global).maxY)
            let progress = min(1, covered / max(1, keyboardHeight))
            let gap = max(rest - covered, Self.keyboardGap)
            let width = geometry.size.width
            let extra = max(0, width - (collapsedWidth ?? width))
            Group {
                if draggable {
                    content.modifier(KeyboardDrag(gap: isKeyboardShown ? Self.keyboardGap : nil))
                } else {
                    content
                }
            }
            .overlay(alignment: .top) {
                above
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.top) { $0[.bottom] }
            }
            .padding(.horizontal, extra * (1 - progress) / 2)
            .padding(.bottom, gap)
            .transaction(value: covered > 0) { transaction in
                if covered == 0, transaction.animation == nil {
                    transaction.animation = .easeOut(duration: 0.18)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { notification in
            if let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
               abs(keyboardHeight - frame.height) > 0.5 {
                keyboardHeight = frame.height
            }
            if !isKeyboardShown {
                isKeyboardShown = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isKeyboardShown {
                isKeyboardShown = false
            }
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
        .scrollDisabled(gap == nil)
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .background {
            KeyboardDismissArea(padding: gap.map { height + $0 } ?? 0)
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
            didSet {
                if oldValue != padding {
                    parent?.view.keyboardLayoutGuide.keyboardDismissPadding = padding
                }
            }
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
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
