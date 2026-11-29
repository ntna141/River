import AppKit
import Observation
import SwiftUI

@MainActor
final class CatchPopup {
    enum Message {
        case caught
        case pageNotRead
        case modelNotReady

        var size: CGSize {
            switch self {
            case .caught: CGSize(width: 160, height: 70)
            case .pageNotRead, .modelNotReady: CGSize(width: 300, height: 86)
            }
        }

        var seconds: Double {
            switch self {
            case .caught: 1.6
            case .pageNotRead, .modelNotReady: 4
            }
        }
    }

    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(over window: CGRect, _ message: Message = .caught) {
        hiding?.cancel()
        panel?.orderOut(nil)

        let state = PopupState()
        let panel = CatchOverlay.panel(frame(over: window, size: message.size), showing: CatchPopupView(state: state, message: message))
        self.panel = panel

        hiding = Task {
            try? await Task.sleep(for: .seconds(message.seconds))
            guard !Task.isCancelled else { return }
            state.shown = false
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private func frame(over window: CGRect, size: CGSize) -> NSRect {
        let caught = CatchOverlay.rect(of: window)
        var origin = CGPoint(x: caught.midX - size.width / 2, y: caught.minY + 16)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: caught.midX, y: caught.midY)) }) {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - size.width - 8)
            origin.y = min(max(origin.y, screen.visibleFrame.minY + 8), screen.visibleFrame.maxY - size.height - 8)
        }
        return NSRect(origin: origin, size: size)
    }
}

@MainActor @Observable
private final class PopupState {
    var shown = false
}

private struct CatchPopupView: View {
    let state: PopupState
    let message: CatchPopup.Message

    var body: some View {
        Group {
            switch message {
            case .caught:
                Label("Caught", systemImage: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.9), in: .rect(cornerRadius: 11, style: .continuous))
            case .pageNotRead:
                notice("Page not read", "Stay on the window until the frame fades.")
            case .modelNotReady:
                notice("Not caught", "River is still getting ready. Try again in a moment.")
            }
        }
        .foregroundStyle(.white)
        .scaleEffect(state.shown ? 1 : 0.1, anchor: .bottom)
        .opacity(state.shown ? 1 : 0)
        .animation(.spring(duration: 0.4, bounce: 0.3), value: state.shown)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onAppear { state.shown = true }
    }

    private func notice(_ title: String, _ hint: String) -> some View {
        VStack(spacing: 3) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.multicolor)
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.black.opacity(0.9), in: .rect(cornerRadius: 14, style: .continuous))
    }
}
