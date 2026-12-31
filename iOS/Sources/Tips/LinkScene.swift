import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

enum LinkBeat: Int, TipBeat {
    case page, tapShare, row, tapRiver, form, reachSave, tapSave, saved
    case home, tapApp, library, tapCard, preview, reachText, tapText, text

    var step: Int {
        switch self {
        case .page, .tapShare: 0
        case .row, .tapRiver, .form, .reachSave, .tapSave, .saved: 1
        case .home, .tapApp, .library, .tapCard: 2
        case .preview, .reachText, .tapText, .text: 3
        }
    }

    var seconds: Double {
        switch self {
        case .page, .row, .home: 1.1
        case .library: 1.5
        case .preview: 1.2
        case .tapShare, .tapRiver, .tapSave, .tapApp, .tapCard, .tapText: 0.35
        case .form, .reachSave, .saved, .reachText: 0.7
        case .text: 2.8
        }
    }

    var finger: CGPoint? {
        switch self {
        case .page, .tapShare: LinkScene.share
        case .row, .tapRiver: CGPoint(x: ShareRowMock.tileX(0, isScrolled: false), y: ShareRowMock.rowY)
        case .reachSave, .tapSave: LinkScene.save
        case .home, .tapApp: LinkScene.app
        case .library, .tapCard: LinkScene.savedCard
        case .reachText, .tapText: LinkScene.textTab
        case .form, .saved, .preview, .text: nil
        }
    }

    var isPressing: Bool {
        switch self {
        case .tapShare, .tapRiver, .tapSave, .tapApp, .tapCard, .tapText: true
        case .page, .row, .form, .reachSave, .saved, .home, .library, .preview, .reachText, .text: false
        }
    }
}

struct LinkScene: View {
    nonisolated static let share = CGPoint(x: 140, y: 262)
    nonisolated static let save = CGPoint(x: 140, y: 256)
    nonisolated static let textTab = CGPoint(x: 181, y: 30)
    nonisolated static let app = CGPoint(x: 173, y: 131)
    nonisolated static let savedCard = CGPoint(x: 75, y: 96)
    private static let tab = CGSize(width: 82, height: 26)
    private static let width = TipStage.size.width - 28
    private static let pictureHeight: CGFloat = 154
    private static let cardSize = CGSize(width: 122, height: 114)
    private static let title = "How rivers move sediment"

    let beat: LinkBeat

    private var isText: Bool { beat == .text }

    var body: some View {
        ZStack {
            page
            if beat == .row || beat == .tapRiver {
                ShareRowMock(isRiverFirst: true, isScrolled: false)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
            if beat >= .form && beat <= .tapSave {
                SaveFormMock()
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }
            if beat >= .home {
                home
                    .transition(.opacity)
                    .zIndex(3)
            }
            if beat >= .library {
                library
                    .transition(.asymmetric(
                        insertion: .scale(
                            scale: 0.16,
                            anchor: UnitPoint(x: Self.app.x / TipStage.size.width, y: Self.app.y / TipStage.size.height)
                        ).combined(with: .opacity),
                        removal: .opacity
                    ))
                    .zIndex(4)
            }
            if beat >= .preview {
                item
                    .transition(.asymmetric(insertion: .move(edge: .bottom), removal: .opacity))
                    .zIndex(5)
            }
        }
        .frame(width: TipStage.size.width, height: TipStage.size.height)
    }

    private var page: some View {
        ZStack {
            screen {
                address
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    picture
                    moreLines
                }
            }
            ShareButtonMock()
                .position(Self.share)
        }
    }

    private var home: some View {
        ZStack {
            ForEach(0..<16, id: \.self) { index in
                let point = CGPoint(x: 41 + 66 * CGFloat(index % 4), y: 51 + 80 * CGFloat(index / 4))
                if index == 6 {
                    RiverMark(size: 46)
                        .scaleEffect(beat == .tapApp ? 0.92 : 1)
                        .position(point)
                    Text("River")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .position(x: point.x, y: point.y + 33)
                } else {
                    RoundedRectangle(cornerRadius: 46 * 0.225, style: .continuous)
                        .fill(Palette.faint)
                        .frame(width: 46, height: 46)
                        .position(point)
                    PlaceholderBar(width: 28, height: 5)
                        .position(x: point.x, y: point.y + 33)
                }
            }
        }
        .frame(width: TipStage.size.width, height: TipStage.size.height)
        .background(Palette.well)
    }

    private var library: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(["Library", "Notes", "Docs", "Links"], id: \.self) { name in
                    Text(name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(name == "Library" ? Palette.ink : Palette.gray)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(name == "Library" ? Palette.chip : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            HStack(spacing: 8) {
                savedCard
                noteCard("Reading list", "Three papers on attention, one on memory, and the long piece about maps.")
            }
            HStack(spacing: 8) {
                noteCard("Ideas for the essay", "Start with the walk home, not the argument. Keep the second section short.")
                noteCard("Trip to the coast", "Train at nine, then the path along the cliffs. Pack a rain jacket.")
            }
        }
        .padding(.horizontal, 14)
        .frame(width: TipStage.size.width, height: TipStage.size.height, alignment: .top)
        .background(Palette.well)
    }

    private var savedCard: some View {
        let scale = Self.cardSize.width / Self.width
        return VStack(alignment: .leading, spacing: 0) {
            picture
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: Self.cardSize.width, height: Self.pictureHeight * scale, alignment: .topLeading)
            Rectangle().fill(Palette.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("example.com")
                    .font(.system(size: 9))
                    .foregroundStyle(Palette.gray)
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
        }
        .cardSurface(Self.cardSize)
        .scaleEffect(beat == .tapCard ? 0.96 : 1)
    }

    private func noteCard(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.ink)
            Text(text)
                .font(.system(size: 9))
                .lineSpacing(2)
                .foregroundStyle(Palette.gray)
        }
        .padding(10)
        .cardSurface(Self.cardSize)
    }

    private var item: some View {
        screen {
            tabs
        } content: {
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    picture
                    facts
                }
                .opacity(isText ? 0 : 1)
                words.opacity(isText ? 1 : 0)
            }
        }
    }

    private func screen(@ViewBuilder top: () -> some View, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 14) {
            top().frame(height: 30)
            content()
                .frame(width: Self.width, height: 260, alignment: .top)
                .background(Palette.card)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Palette.edge) }
        }
        .padding(.top, 15)
        .frame(width: TipStage.size.width, height: TipStage.size.height, alignment: .top)
        .background(Palette.well)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    private var address: some View {
        Text("example.com")
            .font(.system(size: 11))
            .foregroundStyle(Palette.gray)
            .frame(width: 150, height: 26)
            .background(Palette.chip, in: Capsule())
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            tab("Preview", symbol: "photo", isOn: !isText)
            tab("Text", symbol: "text.alignleft", isOn: isText)
        }
        .background(alignment: isText ? .trailing : .leading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Palette.knob)
                .shadow(color: Palette.lift, radius: 2, y: 1)
                .frame(width: Self.tab.width, height: Self.tab.height)
        }
        .padding(2)
        .background(Palette.chip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func tab(_ name: String, symbol: String, isOn: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(name).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(isOn ? Palette.ink : Palette.gray)
        .frame(width: Self.tab.width, height: Self.tab.height)
    }

    private var picture: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.title)
                .font(.system(size: 16, weight: .bold))
                .kerning(-0.5)
                .foregroundStyle(Palette.ink)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array([84, 84, 84, 50, 84, 84, 62].enumerated()), id: \.offset) { _, width in
                        PlaceholderBar(width: width, height: 5)
                    }
                }
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Palette.chip)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(Palette.gray)
                    }
                    .frame(height: 90)
            }
        }
        .padding(16)
        .frame(width: Self.width, height: Self.pictureHeight, alignment: .topLeading)
    }

    private var moreLines: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach([220, 206, 214], id: \.self) { width in
                PlaceholderBar(width: width, height: 5)
            }
        }
        .padding(.horizontal, 16)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Palette.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(Self.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("example.com")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.gray)
            }
            .padding(16)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("A river carries what it can lift. Faster water lifts larger grains, and slower water lets them go again.")
            heading("Three ways to travel")
            Text("•  Rolling along the bed")
            Text("•  Bouncing in short hops")
            Text("•  Hanging in the water for days")
            heading("Where it settles")
            Text("Sand drops first, on the inside of a bend. Silt goes on to the sea.")
        }
        .font(.system(size: 12))
        .lineSpacing(2)
        .foregroundStyle(Palette.body)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: Self.width, alignment: .topLeading)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.top, 5)
    }
}

private extension View {
    func cardSurface(_ size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Palette.card)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Palette.edge) }
    }
}
