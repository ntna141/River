#if os(iOS)
import UIKit

@MainActor
enum CaretScroll {
    private static let margin: CGFloat = 16

    static func reveal(after delay: Duration = .zero) {
        Task {
            try? await Task.sleep(for: delay)
            guard let text = focused(), let selection = text.selectedTextRange,
                  let scroll = sequence(first: text.superview, next: { $0?.superview }).lazy.compactMap({ $0 as? UIScrollView }).first
            else { return }
            text.layoutIfNeeded()
            scroll.layoutIfNeeded()
            let caret = scroll.convert(text.caretRect(for: selection.end), from: text)
            guard !caret.isNull, !caret.isInfinite else { return }
            scroll.scrollRectToVisible(caret.insetBy(dx: 0, dy: -margin), animated: true)
        }
    }

    private static func focused() -> UITextView? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.lazy.compactMap(focused(in:)).first
    }

    private static func focused(in view: UIView) -> UITextView? {
        if let text = view as? UITextView, text.isFirstResponder { return text }
        return view.subviews.lazy.compactMap(focused(in:)).first
    }
}
#endif
