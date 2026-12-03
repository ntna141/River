import SwiftUI

@MainActor @Observable
public final class Toast {
    public private(set) var text = ""
    public private(set) var symbol = "checkmark"
    public private(set) var isShown = false
    public private(set) var shows = 0
    private var hiding: Task<Void, Never>?

    public init() {}

    public func show(_ text: String, symbol: String = "checkmark") {
        self.text = text
        self.symbol = symbol
        isShown = true
        shows += 1
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled {
                isShown = false
            }
        }
    }
}

public struct ConfirmationBadge: View {
    public let toast: Toast

    public init(toast: Toast) {
        self.toast = toast
    }

    public var body: some View {
        Image(systemName: toast.symbol)
            .font(Toolbar.badgeSymbol)
            .foregroundStyle(Palette.ink)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: toast.shows)
            .frame(width: Toolbar.badgeSize, height: Toolbar.badgeSize)
            .surface(Circle(), radius: 15, y: 10)
            .scaleEffect(toast.isShown ? 1 : 0.4)
            .opacity(toast.isShown ? 1 : 0)
            .animation(.spring(duration: 0.4, bounce: 0.35), value: toast.isShown)
            .accessibilityLabel(toast.text)
            .accessibilityHidden(!toast.isShown)
            .allowsHitTesting(false)
    }
}

extension View {
    public func confirming(_ toast: Toast) -> some View {
        overlay(alignment: .trailing) {
            ConfirmationBadge(toast: toast)
                .alignmentGuide(.trailing) { $0[.leading] - Toolbar.gap }
        }
    }
}
