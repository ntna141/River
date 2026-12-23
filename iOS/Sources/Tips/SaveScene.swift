import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

enum SaveBeat: Int, TipBeat {
    case page, tapShare, row, tapRiver, form, note, reachSave, tapSave, saved

    var step: Int {
        switch self {
        case .page, .tapShare: 0
        case .row, .tapRiver: 1
        case .form, .note, .reachSave, .tapSave, .saved: 2
        }
    }

    var seconds: Double {
        switch self {
        case .page, .row, .note: 1.1
        case .tapShare, .tapRiver, .tapSave: 0.35
        case .form, .reachSave: 0.8
        case .saved: 1.4
        }
    }

    var finger: CGPoint? {
        switch self {
        case .page, .tapShare: SaveScene.share
        case .row, .tapRiver: CGPoint(x: ShareRowMock.tileX(0, isScrolled: false), y: ShareRowMock.rowY)
        case .form, .note, .saved: nil
        case .reachSave, .tapSave: SaveScene.save
        }
    }

    var isPressing: Bool {
        switch self {
        case .tapShare, .tapRiver, .tapSave: true
        case .page, .row, .form, .note, .reachSave, .saved: false
        }
    }
}

struct SaveScene: View {
    nonisolated static let share = CGPoint(x: 140, y: 262)
    nonisolated static let save = CGPoint(x: 140, y: 256)
    private nonisolated static let formHeight: CGFloat = 220

    let beat: SaveBeat

    var body: some View {
        ZStack {
            PagePlaceholder()
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 40, height: 40)
                .background(Palette.raised, in: Circle())
                .overlay { Circle().strokeBorder(Palette.edge) }
                .position(Self.share)
            if beat == .row || beat == .tapRiver {
                ShareRowMock(isRiverFirst: true, isScrolled: false)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
            if beat >= .form && beat <= .tapSave {
                form
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Save to River")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.blue)
                    .frame(width: 28, height: 28)
                    .background(.blue.opacity(0.14), in: Control.shape)
                VStack(alignment: .leading, spacing: 6) {
                    PlaceholderBar(width: 116)
                    PlaceholderBar(width: 70, height: 5)
                }
            }
            .padding(.top, 14)
            Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 12)
            Text("Notes")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.gray)
            ZStack(alignment: .leading) {
                Text("Add a note")
                    .foregroundStyle(Palette.gray.opacity(0.6))
                    .opacity(beat == .form ? 1 : 0)
                Text("Read this weekend")
                    .foregroundStyle(Palette.body)
                    .opacity(beat == .form ? 0 : 1)
            }
            .font(.system(size: 13))
            .padding(.top, 6)
            Spacer(minLength: 0)
            Label("Save", systemImage: "bookmark")
                .labelStyle(ActionLabelStyle())
                .font(Control.strong)
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .overlay { Toolbar.shape.strokeBorder(Palette.edge) }
        }
        .padding(16)
        .frame(width: TipStage.size.width, height: Self.formHeight, alignment: .topLeading)
        .background(Palette.raised)
        .clipShape(TipStage.shape)
        .shadow(color: Palette.float, radius: 12, y: 4)
        .position(x: TipStage.size.width / 2, y: TipStage.size.height - Self.formHeight / 2)
    }
}
