import AppKit
import Observation
import SwiftUI

@MainActor
final class CatchFrame {
    private static let margin: CGFloat = 5

    private var panel: NSPanel?
    private var state: FrameState?
    private var transition: Task<Void, Never>?

    func show(around window: CGRect) {
        transition?.cancel()
        panel?.orderOut(nil)

        let state = FrameState()
        let around = CatchOverlay.rect(of: window).insetBy(dx: -Self.margin, dy: -Self.margin)
        let shown = CatchOverlay.screen(for: around).map { around.intersection($0.frame) } ?? around
        panel = CatchOverlay.panel(shown.isEmpty ? around : shown, showing: CatchFrameView(state: state))
        self.state = state

        transition = Task {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, state.phase == .waiting else { return }
            state.phase = .shown
        }
    }

    func finish() {
        guard let panel, let state, state.phase != .gone else { return }
        transition?.cancel()
        state.phase = .gone
        transition = Task {
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            if self.panel === panel {
                self.panel = nil
            }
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
        Rectangle()
            .strokeBorder(.white, lineWidth: 2)
            .shadow(color: .black.opacity(0.25), radius: 3)
            .opacity(state.phase == .shown ? 1 : 0)
            .animation(.easeOut(duration: state.phase == .gone ? 0.25 : 0.12), value: state.phase)
    }
}
