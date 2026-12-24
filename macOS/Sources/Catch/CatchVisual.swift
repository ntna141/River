import RiverDesign
import RiverHelperLink
import RiverMacCapture
import RiverUI
import SwiftUI

struct CatchVisual: View {
    let stage: CatchStage
    let chrome: ChromeExtension
    let trial: CatchTrial
    let drill: ChordDrill
    let shortcuts: ShortcutStore

    private static let red = Color(red: 0.93, green: 0.35, blue: 0.29)
    private static let faint = Color.secondary.opacity(0.35)

    var body: some View {
        ZStack {
            switch stage {
            case .read:
                WindowShape(text: .reading, outline: Self.faint)
            case .capture:
                WindowShape(outline: Self.red).pulsing(from: 0.35, every: 1.2)
            case .chrome:
                extensionScene
            case .press:
                pressScene
            case .page:
                pageScene
            case .search:
                NotchScene(
                    symbol: "magnifyingglass", keys: shortcuts[.search], typed: trial.hasSearched ? trial.query : nil, isDone: trial.hasSearched,
                    examples: ["that article about rivers", "the receipt from Tuesday", "slides with the blue chart"]
                )
            case .note:
                NotchScene(
                    symbol: "square.and.pencil", keys: shortcuts[.note], typed: nil, isDone: trial.isNoteWritten,
                    examples: ["Call Ben about Friday", "Idea: a tag for recipes", "Read the river piece again"]
                )
            case .intro, .ready, .finished:
                Keys(text: shortcuts[.capture].spacedLabel)
            }
        }
        .transition(.opacity)
        .id(stage == .ready || stage == .finished ? .intro : stage)
    }

    private var extensionScene: some View {
        WindowShape(outline: Self.faint, hasBar: true, isExtended: chrome.isConnected)
            .overlay {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: chrome.isConnected ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(chrome.isConnected ? AnyShapeStyle(.primary) : AnyShapeStyle(Self.faint))
                        .pulsing(from: chrome.isConnected ? 1 : 0.35, every: 1.2)
                    if chrome.isConnected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Palette.good)
                            .background(Palette.raised, in: Circle())
                            .offset(x: 7, y: 4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.top, 20)
            }
            .animation(.spring(duration: 0.4, bounce: 0.3), value: chrome.isConnected)
    }

    private var pressScene: some View {
        VStack(spacing: 30) {
            WindowShape(text: .still, outline: drill.isHolding || drill.result == .captured ? AnyShapeStyle(Self.red) : AnyShapeStyle(Self.faint))
                .overlay(alignment: .bottom) {
                    if let result = drill.result {
                        Pill(
                            symbol: result == .captured ? "checkmark" : "xmark",
                            title: result == .captured ? "Captured" : "Not captured"
                        )
                        .offset(y: 13)
                        .transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
                    }
                }
            HStack(spacing: 10) {
                ForEach(drill.caps, id: \.glyph) { cap in
                    KeyCap(glyph: cap.glyph, isDown: drill.held.contains(cap.key))
                }
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: drill.result)
        .animation(.easeOut(duration: 0.1), value: drill.held)
    }

    @ViewBuilder private var pageScene: some View {
        if trial.caught == nil {
            WindowShape(text: .reading, outline: Self.red, hasBar: chrome.hasBrowser, isExtended: chrome.hasBrowser)
                .pulsing(from: 0.45, every: 1.2)
        } else {
            WindowShape(text: .still, outline: Self.red, hasBar: chrome.hasBrowser, isExtended: chrome.hasBrowser)
                .overlay(alignment: .bottom) {
                    Pill(symbol: "checkmark", title: "Captured").offset(y: 13)
                }
                .transition(.opacity)
        }
    }
}

private struct Keys: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 36, weight: .semibold))
            .pulsing(to: 0.3, every: 1.4)
    }
}

private struct KeyCap: View {
    let glyph: String
    let isDown: Bool

    private static let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

    var body: some View {
        Text(glyph)
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(isDown ? Palette.raised : Palette.ink)
            .frame(width: 58, height: 58)
            .background {
                if isDown {
                    Self.shape.fill(Palette.ink)
                } else {
                    Self.shape
                        .fill(Palette.raised)
                        .shadow(color: Palette.lift, radius: 3, y: 1)
                    Self.shape.strokeBorder(Palette.edge)
                }
            }
            .scaleEffect(isDown ? 0.94 : 1)
    }
}

private struct Pill: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 27)
        .surface(RoundedRectangle(cornerRadius: 9, style: .continuous), radius: 8, y: 3)
    }
}

private struct WindowShape<Outline: ShapeStyle>: View {
    enum Lines {
        case none, still, reading
    }

    var text = Lines.none
    let outline: Outline
    var hasBar = false
    var isExtended = false

    private let lines: [CGFloat] = [92, 126, 109, 74]

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(outline, lineWidth: 2)
            .frame(width: 172, height: 120)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    if hasBar {
                        bar
                    }
                    if text != .none {
                        VStack(alignment: .leading, spacing: 11) {
                            ForEach(hasBar ? Array(lines.dropLast()) : lines, id: \.self) { width in
                                Capsule()
                                    .fill(.secondary.opacity(0.35))
                                    .frame(width: width, height: 6)
                                    .overlay(alignment: .leading) {
                                        if text == .reading {
                                            Capsule()
                                                .fill(.primary)
                                                .phaseAnimator([0, 1]) { view, fill in
                                                    view.frame(width: width * fill)
                                                } animation: { _ in .easeInOut(duration: 1.5) }
                                        }
                                    }
                            }
                        }
                        .padding(.top, hasBar ? 16 : 23)
                        .padding(.leading, 18)
                    }
                }
            }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(.secondary.opacity(0.35))
                        .frame(width: 5, height: 5)
                }
                Capsule()
                    .fill(.secondary.opacity(0.2))
                    .frame(height: 8)
                    .padding(.leading, 6)
                Image(systemName: isExtended ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isExtended ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary.opacity(0.5)))
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            Rectangle()
                .fill(.secondary.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 2)
        }
        .frame(width: 172)
    }
}

private struct NotchScene: View {
    let symbol: String
    let keys: HotKey
    let typed: String?
    let isDone: Bool
    let examples: [String]

    private static let shape = UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous)

    var body: some View {
        ZStack(alignment: .top) {
            Keys(text: keys.spacedLabel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 70)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: isDone ? "checkmark" : symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isDone ? Palette.good : .white.opacity(0.55))
                        .frame(width: 14)
                    if let typed {
                        Text(typed)
                    } else {
                        Typing(examples: examples)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                ForEach([150, 112] as [CGFloat], id: \.self) { width in
                    Capsule()
                        .fill(.white.opacity(0.14))
                        .frame(width: width, height: 6)
                        .padding(.leading, 21)
                }
            }
            .padding(EdgeInsets(top: 18, leading: 16, bottom: 18, trailing: 16))
            .frame(width: 226)
            .background(.black, in: Self.shape)
            .overlay(Self.shape.strokeBorder(.white.opacity(0.1)))
            .animation(.easeOut(duration: 0.2), value: isDone)
        }
    }
}

private struct Typing: View {
    let examples: [String]
    @State private var start = Date.now

    private static let perLetter = 0.07
    private static let rest = 1.7

    var body: some View {
        TimelineView(.periodic(from: start, by: Self.perLetter)) { context in
            Text(shown(after: context.date.timeIntervalSince(start)))
        }
    }

    private func shown(after elapsed: TimeInterval) -> String {
        let lengths = examples.map { Double($0.count) * Self.perLetter + Self.rest }
        var left = elapsed.truncatingRemainder(dividingBy: max(lengths.reduce(0, +), Self.perLetter))
        for (example, length) in zip(examples, lengths) {
            if left < length {
                return String(example.prefix(Int(left / Self.perLetter)))
            }
            left -= length
        }
        return ""
    }
}

extension View {
    fileprivate func pulsing(from low: Double = 1, to high: Double = 1, every seconds: Double) -> some View {
        phaseAnimator([low, high]) { view, opacity in
            view.opacity(opacity)
        } animation: { _ in .easeInOut(duration: seconds) }
    }
}
