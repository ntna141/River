import RiverDesign
import SwiftUI
import UIKit

struct ActionButtonSetup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAssigning = false
    @State private var showLinkError = false

    private static let shortcut = URL(string: "https://www.icloud.com/shortcuts/288b611502e64bc49e5c77b0cbca72f4")!

    private var isPaused: Bool { scenePhase != .active || reduceMotion }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: isAssigning ? "Set up the Action button" : "Save screenshots to River", close: { dismiss() })
            if isAssigning {
                TipDemo(
                    steps: [
                        Text("Go to **Settings** → **Action Button**."),
                        Text("Swipe to **Shortcut** and tap **Choose a Shortcut**."),
                        Text("Select **Save to River**."),
                        Text("Press and hold the Action button to try it."),
                    ],
                    isPaused: isPaused, startAt: reduceMotion ? .chosen : .settings
                ) { (beat: ActionBeat) in
                    ActionScene(beat: beat)
                }
            } else {
                Text("Set up the **Action button** to save a screenshot with one long press.")
                    .font(.body)
                    .foregroundStyle(Palette.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                TipDemo(steps: [], isPaused: isPaused, startAt: .page) { (beat: ActionBeat) in
                    ActionScene(beat: beat)
                }
                Text("In Shortcuts, tap **Add Shortcut**, then return to River.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.body)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            VStack(spacing: 4) {
                if isAssigning {
                    Button("Done") { dismiss() }
                        .buttonStyle(WideButtonStyle(tone: .filled))
                    Button("Open Shortcut Again", action: getShortcut)
                        .buttonStyle(WideButtonStyle(tone: .plain))
                } else {
                    Button("Get Shortcut", systemImage: "arrow.up.forward.app", action: getShortcut)
                        .buttonStyle(WideButtonStyle(tone: .filled))
                    Button("I already added it") { isAssigning = true }
                        .buttonStyle(WideButtonStyle(tone: .plain))
                }
            }
            .padding(EdgeInsets(top: 12, leading: 24, bottom: 4, trailing: 24))
        }
        .background(Palette.raised.ignoresSafeArea())
        .alert("Couldn’t open the shortcut", isPresented: $showLinkError) {
            Button("Try Again", action: getShortcut)
            Button("Copy Link") { UIPasteboard.general.url = Self.shortcut }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func getShortcut() {
        openURL(Self.shortcut) { opened in
            if opened {
                isAssigning = true
            } else {
                showLinkError = true
            }
        }
    }
}

enum ActionBeat: Int, TipBeat {
    case settings, swiped, reachChoose, tapChoose, chosen, page, press, saved

    var step: Int {
        switch self {
        case .settings: 0
        case .swiped, .reachChoose, .tapChoose: 1
        case .chosen: 2
        case .page, .press, .saved: 3
        }
    }

    var seconds: Double {
        switch self {
        case .saved: 2
        case .tapChoose: 0.35
        case .settings, .swiped, .chosen, .press: 1.1
        case .reachChoose, .page: 0.8
        }
    }

    var finger: CGPoint? {
        switch self {
        case .reachChoose, .tapChoose: ActionScene.choice
        case .settings: CGPoint(x: 210, y: 120)
        case .swiped: CGPoint(x: 80, y: 120)
        case .page, .press: ActionScene.button
        case .chosen, .saved: nil
        }
    }

    var isPressing: Bool {
        self == .swiped || self == .tapChoose || self == .press
    }
}

struct ActionScene: View {
    nonisolated static let choice = CGPoint(x: 140, y: 242)
    nonisolated static let button = CGPoint(x: 10, y: 92)

    let beat: ActionBeat

    private var center: CGFloat { TipStage.size.width / 2 }
    private var isShortcut: Bool { beat >= .swiped }

    var body: some View {
        ZStack {
            if beat <= .chosen {
                settings.transition(.opacity)
            } else {
                capture.transition(.opacity)
            }
        }
        .frame(width: TipStage.size.width, height: TipStage.size.height)
    }

    private var settings: some View {
        ZStack {
            title("Action Button")
            option("Silent Mode", symbol: "bell.slash.fill")
                .position(x: isShortcut ? center - TipStage.size.width : center, y: 122)
            option("Shortcut", symbol: "square.2.layers.3d.fill")
                .position(x: isShortcut ? center : center + TipStage.size.width, y: 122)
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { index in
                    Circle()
                        .fill(index == (isShortcut ? 3 : 0) ? Palette.ink : Palette.faint)
                        .frame(width: 6, height: 6)
                }
            }
            .position(x: center, y: 200)
            if isShortcut {
                Text(beat == .chosen ? "Save to River" : "Choose a Shortcut")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.opacity)
                    .frame(width: 170, height: 36)
                    .background(Palette.raised, in: Capsule())
                    .overlay { Capsule().strokeBorder(Palette.edge) }
                    .position(Self.choice)
                    .transition(.opacity)
            }
        }
    }

    private func option(_ name: String, symbol: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 72, height: 72)
                .background(Palette.raised, in: Circle())
                .overlay { Circle().strokeBorder(Palette.edge) }
            Text(name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
        }
    }

    private var capture: some View {
        ZStack {
            if beat == .saved {
                HStack(spacing: 8) {
                    RiverMark(size: 24)
                    Text("River")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                }
                .position(x: center, y: 34)
                ForEach(1..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Palette.chip)
                        .frame(width: 100, height: 104)
                        .position(card(index))
                }
            } else {
                Capsule()
                    .fill(Palette.ink)
                    .frame(width: 6, height: 40)
                    .position(x: beat == .press ? 1 : 4, y: Self.button.y)
            }
            PagePlaceholder()
                .background(Palette.raised)
                .clipShape(TipStage.shape)
                .overlay { TipStage.shape.strokeBorder(Palette.edge) }
                .overlay { TipStage.shape.fill(.white.opacity(beat == .press ? 0.7 : 0)) }
                .scaleEffect(beat == .saved ? 104 / TipStage.size.height : 0.86)
                .position(beat == .saved ? card(0) : CGPoint(x: center, y: TipStage.size.height / 2))
        }
    }

    private func card(_ index: Int) -> CGPoint {
        CGPoint(x: index.isMultiple(of: 2) ? 78 : 202, y: index < 2 ? 116 : 232)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .position(x: center, y: 32)
    }
}
