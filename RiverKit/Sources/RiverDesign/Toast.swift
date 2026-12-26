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
        present(text, symbol: symbol, for: undo == nil ? Self.readingTime(of: text) : 5, undo: undo)
    }

    public func fail(_ text: String) {
        present(text, symbol: "exclamationmark.triangle", for: max(3, Self.readingTime(of: text)), undo: nil)
    }

    public func performUndo() {
        let action = undo
        undo = nil
        action?()
    }

    private static func readingTime(of text: String) -> Double {
        min(4, max(1.4, Double(text.count) * 0.1))
    }

    private func present(_ text: String, symbol: String, for seconds: Double, undo: (@MainActor () -> Void)?) {
        self.text = text
        self.symbol = symbol
        self.undo = undo
        isShown = true
        shows += 1
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled {
                isShown = false
            }
        }
    }
}

public struct ToastPill: View {
    private static var height: CGFloat { 36 * Toolbar.scale }
    private let toast: Toast

    public init(toast: Toast) {
        self.toast = toast
    }

    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: toast.symbol)
                .font(.system(size: 12 * Toolbar.scale, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Text(toast.text)
                .font(Toolbar.strong)
                .lineLimit(2)
                .padding(.vertical, 8)
            if toast.undo != nil {
                Button(action: toast.performUndo) {
                    Text("Undo")
                        .font(Toolbar.strong)
                        .underline()
                        .fixedSize()
                        .frame(height: Self.height)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 14)
        .frame(minHeight: Self.height)
        .fixedSize(horizontal: false, vertical: true)
        .floating(in: Capsule())
        .scaleEffect(toast.isShown ? 1 : 0.92)
        .offset(y: toast.isShown ? 0 : 8)
        .opacity(toast.isShown ? 1 : 0)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: toast.isShown)
        .allowsHitTesting(toast.isShown && toast.undo != nil)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!toast.isShown)
    }
}

extension View {
    public func confirming(_ toast: Toast) -> some View {
        overlay(alignment: .top) {
            ToastPill(toast: toast)
                .frame(width: 340 * Toolbar.scale)
                .alignmentGuide(.top) { $0[.bottom] + Toolbar.gap }
        }
    }
}
