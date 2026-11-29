import SwiftUI

@MainActor @Observable
final class Toast {
    private(set) var text = ""
    private(set) var symbol = "checkmark"
    private(set) var isShown = false
    private(set) var shows = 0
    private var hiding: Task<Void, Never>?

    func show(_ text: String, symbol: String = "checkmark") {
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

struct ConfirmationBadge: View {
    let toast: Toast

    var body: some View {
        Image(systemName: toast.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: toast.shows)
            .frame(width: 38, height: 38)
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
    func confirming(_ toast: Toast) -> some View {
        overlay(alignment: .trailing) {
            ConfirmationBadge(toast: toast)
                .alignmentGuide(.trailing) { $0[.leading] - 8 }
        }
    }
}
