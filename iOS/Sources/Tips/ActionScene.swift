import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

enum ActionBeat: Int, TipBeat {
    case editor, findTake, tapTake, addedTake, findSave, tapSave, addedSave
    case settings, swiped, reachChoose, tapChoose, chosen, page, press, saved

    var step: Int {
        switch self {
        case .editor: 0
        case .findTake, .tapTake, .addedTake: 1
        case .findSave, .tapSave, .addedSave: 2
        case .settings, .swiped: 3
        case .reachChoose, .tapChoose, .chosen, .page, .press, .saved: 4
        }
    }

    var seconds: Double {
        switch self {
        case .editor, .findTake, .findSave, .addedSave, .settings, .swiped, .chosen: 1.1
        case .tapTake, .tapSave, .tapChoose, .press: 0.35
        case .addedTake, .reachChoose, .page: 0.8
        case .saved: 2
        }
    }

    var finger: CGPoint? {
        switch self {
        case .editor, .addedTake: ActionScene.search
        case .findTake, .tapTake, .findSave, .tapSave: ActionScene.result
        case .settings: CGPoint(x: 210, y: 120)
        case .swiped: CGPoint(x: 80, y: 120)
        case .reachChoose, .tapChoose: ActionScene.choose
        case .page, .press: ActionScene.button
        case .addedSave, .chosen, .saved: nil
        }
    }

    var isPressing: Bool {
        switch self {
        case .tapTake, .tapSave, .swiped, .tapChoose, .press: true
        case .editor, .findTake, .addedTake, .findSave, .addedSave, .settings, .reachChoose, .chosen, .page, .saved: false
        }
    }
}

struct ActionScene: View {
    nonisolated static let search = CGPoint(x: 140, y: 258)
    nonisolated static let result = CGPoint(x: 140, y: 212)
    nonisolated static let choose = CGPoint(x: 140, y: 242)
    nonisolated static let button = CGPoint(x: 10, y: 92)

    let beat: ActionBeat

    private var center: CGFloat { TipStage.size.width / 2 }
    private var isShortcut: Bool { beat >= .swiped }

    var body: some View {
        ZStack {
            if beat <= .addedSave {
                editor.transition(.opacity)
            } else if beat <= .chosen {
                settings.transition(.opacity)
            } else {
                capture.transition(.opacity)
            }
        }
        .frame(width: TipStage.size.width, height: TipStage.size.height)
    }

    private var editor: some View {
        ZStack {
            title("New Shortcut")
            if beat >= .addedTake {
                action("Take Screenshot", isRiver: false)
                    .position(x: center, y: 78)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if beat == .addedSave {
                Rectangle()
                    .fill(Palette.faint)
                    .frame(width: 2, height: 12)
                    .position(x: center, y: 104)
                    .transition(.opacity)
                action("Save Screenshot", isRiver: true)
                    .position(x: center, y: 130)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if let found {
                action(found, isRiver: beat >= .findSave)
                    .position(Self.result)
                    .transition(.opacity)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.gray)
                Text(found ?? "Search Actions")
                    .foregroundStyle(found == nil ? Palette.gray : Palette.ink)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(width: TipStage.size.width - 32, height: 36)
            .background(Palette.raised, in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.edge) }
            .position(Self.search)
        }
    }

    private var found: String? {
        switch beat {
        case .findTake, .tapTake: "Take Screenshot"
        case .findSave, .tapSave: "Save Screenshot"
        default: nil
        }
    }

    private func action(_ name: String, isRiver: Bool) -> some View {
        HStack(spacing: 10) {
            if isRiver {
                RiverMark(size: 24)
            } else {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 24, height: 24)
                    .background(Palette.chip, in: Control.chip)
            }
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: TipStage.size.width - 32, height: 40)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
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
                Text(beat == .chosen ? "New Shortcut" : "Choose a Shortcut")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.opacity)
                    .frame(width: 170, height: 36)
                    .background(Palette.raised, in: Capsule())
                    .overlay { Capsule().strokeBorder(Palette.edge) }
                    .position(Self.choose)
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
