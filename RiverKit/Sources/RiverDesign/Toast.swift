import SwiftUI

@MainActor @Observable
public final class Toast {
    public private(set) var text = ""
    public private(set) var symbol = "checkmark"
    public private(set) var isShown = false
    public private(set) var shows = 0
    public private(set) var undo: (@MainActor () -> Void)?
    private var hiding: Task<Void, Never>?

    public init() {}

    public func show(_ text: String, symbol: String = "checkmark", undo: (@MainActor () -> Void)? = nil) {
        self.text = text
        self.symbol = symbol
        self.undo = undo
        isShown = true
        shows += 1
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 1.4 : 5))
            if !Task.isCancelled {
                isShown = false
            }
        }
    }

    public func performUndo() {
        let action = undo
        undo = nil
        action?()
    }
}

public struct ConfirmationBadge: View {
    public let toast: Toast

    public init(toast: Toast) {
        self.toast = toast
    }

    public var body: some View {
        Button(action: toast.performUndo) {
            HStack(spacing: 7) {
                Image(systemName: toast.symbol)
                    .font(Toolbar.badgeSymbol)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: toast.shows)
                if toast.undo != nil {
                    Text("Undo")
                        .font(Toolbar.strong)
                        .fixedSize()
                }
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, toast.undo == nil ? 0 : 14)
            .frame(width: toast.undo == nil ? Toolbar.badgeSize : nil, height: Toolbar.badgeSize)
            .contentShape(Capsule())
            .surface(Capsule(), radius: 15, y: 10)
        }
        .buttonStyle(.plain)
        .scaleEffect(toast.isShown ? 1 : 0.4)
        .opacity(toast.isShown ? 1 : 0)
        .animation(.spring(duration: 0.4, bounce: 0.35), value: toast.isShown)
        .accessibilityLabel(toast.undo == nil ? toast.text : "\(toast.text), Undo")
        .accessibilityHidden(!toast.isShown)
        .allowsHitTesting(toast.isShown && toast.undo != nil)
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
