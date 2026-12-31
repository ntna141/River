import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

protocol TipBeat: CaseIterable, Hashable, Comparable, RawRepresentable<Int>, Sendable where AllCases == [Self] {
    var step: Int { get }
    var seconds: Double { get }
    var finger: CGPoint? { get }
    var isPressing: Bool { get }
}

extension TipBeat {
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum TipStage {
    static let size = CGSize(width: 280, height: 290)
    static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
}

struct TipDemo<Beat: TipBeat, Scene: View>: View {
    let steps: [Text]
    let isPaused: Bool
    var startAt: Beat = Beat.allCases[0]
    @ViewBuilder let scene: (Beat) -> Scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: Beat?

    private var beat: Beat { current ?? startAt }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(steps.indices, id: \.self) { index in
                    let isOn = isPaused || beat.step == index
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(isOn ? Palette.raised : Palette.gray)
                            .frame(width: 20, height: 20)
                            .background(isOn ? Palette.ink : Palette.chip, in: Circle())
                            .accessibilityHidden(true)
                        steps[index]
                            .font(.system(size: 15))
                            .foregroundStyle(isOn ? Palette.ink : Palette.gray)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: beat.step)
            GeometryReader { geometry in
                let scale = min(
                    geometry.size.width / TipStage.size.width, geometry.size.height / TipStage.size.height, 1.3
                )
                stage
                    .scaleEffect(scale)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            .accessibilityHidden(true)
        }
        .padding(EdgeInsets(top: 4, leading: 24, bottom: 0, trailing: 24))
        .task(id: isPaused) {
            guard !isPaused else { return }
            current = startAt
            while !Task.isCancelled {
                for next in Beat.allCases where next >= startAt {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { current = next }
                    try? await Task.sleep(for: .seconds(next.seconds))
                    if Task.isCancelled { return }
                }
            }
        }
    }

    private var stage: some View {
        ZStack {
            scene(beat)
            Circle()
                .fill(Palette.ink.opacity(beat.isPressing ? 0.4 : 0.2))
                .strokeBorder(Palette.raised.opacity(0.8), lineWidth: 1.5)
                .frame(width: 30, height: 30)
                .scaleEffect(beat.isPressing ? 0.78 : 1)
                .opacity(beat.finger == nil ? 0 : 1)
                .position(beat.finger ?? CGPoint(x: TipStage.size.width / 2, y: TipStage.size.height + 20))
        }
        .frame(width: TipStage.size.width, height: TipStage.size.height)
        .background(Palette.well)
        .clipShape(TipStage.shape)
        .overlay { TipStage.shape.strokeBorder(Palette.line) }
        .allowsHitTesting(false)
    }
}

struct RiverMark: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Wave(level: 352).stroke(Color(red: 0.58, green: 0.584, blue: 0.588), style: stroke)
            Wave(level: 672).stroke(.white, style: stroke)
        }
        .frame(width: size, height: size)
        .background(Color(red: 0.07059, green: 0.07843, blue: 0.0902))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }

    private var stroke: StrokeStyle {
        StrokeStyle(lineWidth: size * 96 / 1024, lineCap: .round)
    }

    private struct Wave: Shape {
        let level: CGFloat

        func path(in rect: CGRect) -> Path {
            let scale = rect.width / 1024
            func point(_ x: CGFloat, _ rise: CGFloat) -> CGPoint {
                CGPoint(x: x * scale, y: (level + rise) * scale)
            }
            var path = Path()
            path.move(to: point(213.333, 0))
            path.addCurve(to: point(362.667, -112), control1: point(262.036, -57.376), control2: point(310.446, -112))
            path.addCurve(to: point(512, 0), control1: point(414.887, -112), control2: point(463.298, -57.376))
            path.addCurve(to: point(661.333, 112), control1: point(560.702, 57.376), control2: point(609.113, 112))
            path.addCurve(to: point(810.667, 0), control1: point(713.554, 112), control2: point(761.964, 57.376))
            return path
        }
    }
}

struct PlaceholderBar: View {
    let width: CGFloat
    var height: CGFloat = 7

    var body: some View {
        Capsule()
            .fill(Palette.faint)
            .frame(width: width, height: height)
    }
}

struct PagePlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            PlaceholderBar(width: 150, height: 13)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.chip)
                .frame(height: 92)
            ForEach([232, 214, 226, 160], id: \.self) { width in
                PlaceholderBar(width: width)
            }
        }
        .padding(24)
        .frame(width: TipStage.size.width, height: TipStage.size.height, alignment: .topLeading)
    }
}

struct ShareRowMock: View {
    nonisolated static let height: CGFloat = 158
    nonisolated static let rowY = TipStage.size.height - 68
    private nonisolated static let tile: CGFloat = 46
    private nonisolated static let pitch: CGFloat = 60
    private nonisolated static let inset: CGFloat = 16
    private nonisolated static let width = TipStage.size.width - 20
    private nonisolated static let scrollEnd = pitch * 5 + tile + inset * 2 - width

    let isRiverFirst: Bool
    let isScrolled: Bool

    nonisolated static func tileX(_ index: Int, isScrolled: Bool) -> CGFloat {
        10 + inset + tile / 2 + pitch * CGFloat(index) - (isScrolled ? scrollEnd : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Palette.chip)
                    .frame(width: 32, height: 32)
                    .overlay {
                        Image(systemName: "link")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.gray)
                    }
                VStack(alignment: .leading, spacing: 6) {
                    PlaceholderBar(width: 104)
                    PlaceholderBar(width: 66, height: 5)
                }
            }
            .padding(.horizontal, Self.inset)
            .frame(height: 58)
            Rectangle().fill(Palette.line).frame(height: 1).padding(.horizontal, Self.inset)
            ZStack {
                ForEach(0..<4, id: \.self) { index in
                    app(at: isRiverFirst ? index + 1 : index) {
                        RoundedRectangle(cornerRadius: Self.tile * 0.225, style: .continuous).fill(Palette.faint)
                    } label: {
                        PlaceholderBar(width: 30, height: 5)
                    }
                }
                app(at: isRiverFirst ? 0 : 4) {
                    RiverMark(size: Self.tile)
                } label: {
                    Text("River")
                }
                app(at: 5) {
                    RoundedRectangle(cornerRadius: Self.tile * 0.225, style: .continuous)
                        .fill(Palette.chip)
                        .overlay {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Palette.body)
                        }
                } label: {
                    Text("More")
                }
            }
            .frame(width: Self.width, height: Self.height - 59)
        }
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .background(Palette.raised)
        .clipShape(TipStage.shape)
        .overlay { TipStage.shape.strokeBorder(Palette.edge) }
        .shadow(color: Palette.float, radius: 12, y: 4)
        .position(x: TipStage.size.width / 2, y: TipStage.size.height - 10 - Self.height / 2)
    }

    private func app(at index: Int, @ViewBuilder icon: () -> some View, @ViewBuilder label: () -> some View) -> some View {
        VStack(spacing: 6) {
            icon().frame(width: Self.tile, height: Self.tile)
            label()
                .font(.system(size: 10))
                .foregroundStyle(Palette.body)
                .frame(height: 12)
        }
        .position(x: Self.tileX(index, isScrolled: isScrolled) - 10, y: (Self.height - 59) / 2)
    }
}

struct ShareButtonMock: View {
    var body: some View {
        Image(systemName: "square.and.arrow.up")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: 40, height: 40)
            .background(Palette.raised, in: Circle())
            .overlay { Circle().strokeBorder(Palette.edge) }
    }
}

struct SaveFormMock: View {
    private static let height: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Save to River")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.gray)
                    .frame(width: 28, height: 28)
                    .background(Palette.chip, in: Control.shape)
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
            Text("Add a note")
                .font(.system(size: 13))
                .foregroundStyle(Palette.gray.opacity(0.6))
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
        .frame(width: TipStage.size.width, height: Self.height, alignment: .topLeading)
        .background(Palette.raised)
        .clipShape(TipStage.shape)
        .shadow(color: Palette.float, radius: 12, y: 4)
        .position(x: TipStage.size.width / 2, y: TipStage.size.height - Self.height / 2)
    }
}
