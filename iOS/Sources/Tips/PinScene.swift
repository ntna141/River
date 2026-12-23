import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

enum PinBeat: Int, TipBeat {
    case row, scrolled, tapMore, list, tapEdit, editing, tapAdd, added, lift, dragged, reachDone, tapDone, first

    var step: Int {
        switch self {
        case .row, .scrolled, .tapMore: 0
        case .list, .tapEdit, .editing, .tapAdd: 1
        case .added, .lift, .dragged: 2
        case .reachDone, .tapDone, .first: 3
        }
    }

    var seconds: Double {
        switch self {
        case .row, .scrolled: 1
        case .tapMore, .tapEdit, .tapAdd, .tapDone: 0.35
        case .list, .editing, .added, .reachDone: 0.95
        case .lift: 0.5
        case .dragged: 1
        case .first: 2.2
        }
    }

    var finger: CGPoint? {
        switch self {
        case .row: CGPoint(x: 210, y: ShareRowMock.rowY)
        case .scrolled, .tapMore: CGPoint(x: ShareRowMock.tileX(5, isScrolled: true), y: ShareRowMock.rowY)
        case .list, .tapEdit, .reachDone, .tapDone: PinScene.corner
        case .editing, .tapAdd: CGPoint(x: PinScene.markX, y: PinScene.rowY(3))
        case .added, .lift: CGPoint(x: PinScene.handleX, y: PinScene.favoriteY(1))
        case .dragged: CGPoint(x: PinScene.handleX, y: PinScene.favoriteY(0))
        case .first: nil
        }
    }

    var isPressing: Bool {
        switch self {
        case .tapMore, .tapEdit, .tapAdd, .lift, .dragged, .tapDone: true
        case .row, .scrolled, .list, .editing, .added, .reachDone, .first: false
        }
    }
}

struct PinScene: View {
    nonisolated static let corner = CGPoint(x: 240, y: 32)
    nonisolated static let markX: CGFloat = 32
    nonisolated static let handleX: CGFloat = 246
    private nonisolated static let rowHeight: CGFloat = 38
    private nonisolated static let suggestionsLabelY: CGFloat = 134

    let beat: PinBeat

    nonisolated static func favoriteY(_ index: Int) -> CGFloat { 96 + 42 * CGFloat(index) }
    nonisolated static func rowY(_ index: Int) -> CGFloat { index == 0 ? favoriteY(0) : 118 + 42 * CGFloat(index) }

    private var isListOpen: Bool { beat >= .list && beat <= .tapDone }
    private var isEditing: Bool { beat >= .editing && beat <= .tapDone }
    private var isAdded: Bool { beat >= .added }
    private var isFirst: Bool { beat >= .dragged }

    var body: some View {
        ZStack {
            if isListOpen {
                list
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            } else {
                PagePlaceholder().opacity(0.6)
                ShareRowMock(isRiverFirst: isFirst, isScrolled: beat == .scrolled || beat == .tapMore)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
    }

    private var list: some View {
        ZStack {
            Text("Apps")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .position(x: TipStage.size.width / 2, y: Self.corner.y)
            cornerButton
                .position(Self.corner)
            section("Favorites", y: 66)
            section("Suggestions", y: isAdded ? Self.suggestionsLabelY + 42 : Self.suggestionsLabelY)
            row(isFavorite: true, y: isFirst ? Self.favoriteY(1) : Self.favoriteY(0), bar: 74)
            row(isFavorite: false, y: isAdded ? Self.rowY(2) : Self.rowY(1), bar: 92)
            row(isFavorite: false, y: isAdded ? Self.rowY(3) : Self.rowY(2), bar: 60)
            row(isFavorite: isAdded, y: riverY, bar: nil)
                .scaleEffect(beat == .lift || beat == .dragged ? 1.03 : 1)
                .shadow(color: beat == .lift || beat == .dragged ? Palette.float : .clear, radius: 8, y: 3)
        }
        .frame(width: TipStage.size.width, height: TipStage.size.height)
        .background(Palette.well)
    }

    private var riverY: CGFloat {
        if isFirst { return Self.favoriteY(0) }
        return isAdded ? Self.favoriteY(1) : Self.rowY(3)
    }

    @ViewBuilder private var cornerButton: some View {
        if !isEditing {
            Text("Edit")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Palette.raised, in: Capsule())
        } else if #available(iOS 26.0, *) {
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.blue, in: Circle())
        } else {
            Text("Done")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.blue)
        }
    }

    private func section(_ title: String, y: CGFloat) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.gray)
            .frame(width: TipStage.size.width - 48, alignment: .leading)
            .position(x: TipStage.size.width / 2, y: y)
    }

    private func row(isFavorite: Bool, y: CGFloat, bar: CGFloat?) -> some View {
        HStack(spacing: 10) {
            if isEditing {
                Image(systemName: isFavorite ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white, isFavorite ? .red : .green)
                    .frame(width: 20)
            }
            if let bar {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Palette.faint)
                    .frame(width: 24, height: 24)
                PlaceholderBar(width: bar)
            } else {
                RiverMark(size: 24)
                Text("River")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
            }
            Spacer(minLength: 0)
            if isEditing && isFavorite {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.gray)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 15)
        .frame(width: TipStage.size.width - 24, height: Self.rowHeight)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .position(x: TipStage.size.width / 2, y: y)
    }
}
