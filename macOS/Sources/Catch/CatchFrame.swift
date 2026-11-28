import AppKit
import Observation
import SwiftUI

@MainActor
final class CatchFrame {
    private static let margin: CGFloat = 5

    private var panel: NSPanel?
    private var state: FrameState?
    private var hiding: Task<Void, Never>?

    func show(around window: CGRect) {
        hiding?.cancel()
        panel?.orderOut(nil)

        let state = FrameState()
        panel = CatchOverlay.panel(
            CatchOverlay.rect(of: window).insetBy(dx: -Self.margin, dy: -Self.margin), showing: CatchFrameView(state: state)
        )
        self.state = state
    }

    func finish() {
        guard let panel, let state, state.phase != .gone else { return }
        state.phase = .gone
        hiding = Task {
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}

@MainActor @Observable
private final class FrameState {
    enum Phase {
        case waiting, shown, gone
    }

    var phase = Phase.waiting
}

private struct CatchFrameView: View {
    let state: FrameState

    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(.black.opacity(0.3), lineWidth: 5)
            .overlay(RoundedRectangle(cornerRadius: 17.5, style: .continuous).strokeBorder(.white, lineWidth: 4).padding(0.5))
            .scaleEffect(state.phase == .waiting ? 1.02 : 1)
            .opacity(state.phase == .shown ? 1 : 0)
            .animation(.easeOut(duration: state.phase == .gone ? 0.35 : 0.16), value: state.phase)
            .onAppear {
                if state.phase == .waiting {
                    state.phase = .shown
                }
            }
    }
}
