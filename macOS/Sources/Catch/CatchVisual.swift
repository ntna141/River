import RiverDesign
import RiverHelperLink
import RiverMacCapture
import RiverUI
import SwiftUI

struct CatchVisual: View {
    let stage: CatchStage
    let chrome: ChromeExtension
    let trial: CatchTrial
    let shortcuts: ShortcutStore
    let hasAgents: Bool

    static let red = Color(red: 0.93, green: 0.35, blue: 0.29)
    private static let faint = Color.secondary.opacity(0.35)

    var body: some View {
        ZStack {
            switch stage {
            case .download:
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 88, weight: .medium))
                    .pulsing(from: 0.35, every: 1.2)
            case .read:
                WindowShape(text: .reading, outline: Self.faint)
            case .capture:
                WindowShape(outline: Self.red).pulsing(from: 0.35, every: 1.2)
            case .chrome:
                extensionScene
            case .page:
                pageScene
            case .sorting:
                SortingView()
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
            case .resume:
                NotchScene(
                    symbol: "square.and.pencil", keys: shortcuts[.notch], typed: "Call Ben about Friday", isDone: trial.hasResumed, examples: []
                )
            case .agents:
                TerminalScene(isOn: hasAgents)
            case .tour, .ready, .finished:
                Keys(text: shortcuts[.capture].spacedLabel)
            }
        }
        .transition(.opacity)
        .id(stage == .finished ? .ready : stage)
    }

    private var extensionScene: some View {
        WindowShape(outline: Self.faint, hasBar: true, isExtended: chrome.isConnected)
            .overlay {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: chrome.isConnected ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
                        .font(.system(size: 64, weight: .medium))
                        .foregroundStyle(chrome.isConnected ? AnyShapeStyle(.primary) : AnyShapeStyle(Self.faint))
                        .pulsing(from: chrome.isConnected ? 1 : 0.35, every: 1.2)
                    if chrome.isConnected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(Palette.good)
                            .background(Palette.raised, in: Circle())
                            .offset(x: 11, y: 7)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.top, 38)
            }
            .animation(.spring(duration: 0.4, bounce: 0.3), value: chrome.isConnected)
    }

    @ViewBuilder private var pageScene: some View {
        if trial.caught == nil {
            WindowShape(text: .reading, outline: Self.red, hasBar: chrome.hasBrowser, isExtended: chrome.hasBrowser)
                .pulsing(from: 0.45, every: 1.2)
        } else {
            WindowShape(text: .still, outline: Self.red, hasBar: chrome.hasBrowser, isExtended: chrome.hasBrowser)
                .overlay(alignment: .bottom) {
                    Pill(symbol: "checkmark", title: "Captured").offset(y: 16)
                }
                .transition(.opacity)
        }
    }
}

struct RegionScene: View {
    let isDone: Bool
    let tint: Color

    private static let full = CGSize(width: 212, height: 112)

    var body: some View {
        WindowShape(text: .still, outline: .secondary.opacity(0.35))
            .overlay(alignment: .topLeading) {
                Group {
                    if isDone {
                        selection(1)
                    } else {
                        Color.clear.phaseAnimator([0.12, 1, 1]) { _, share in
                            selection(share)
                        } animation: { _ in .easeInOut(duration: 1.1) }
                    }
                }
                .frame(width: Self.full.width, height: Self.full.height, alignment: .topLeading)
                .offset(x: 90, y: 72)
            }
            .overlay(alignment: .bottom) {
                if isDone {
                    Pill(symbol: "checkmark", title: "Captured")
                        .offset(y: 16)
                        .transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35, bounce: 0.2), value: isDone)
    }

    private func selection(_ share: Double) -> some View {
        Rectangle()
            .fill(tint.opacity(0.12))
            .overlay(Rectangle().strokeBorder(tint, lineWidth: 1.5))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .offset(x: 11, y: 11)
            }
            .frame(width: Self.full.width * share, height: Self.full.height * share)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct Keys: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 46, weight: .semibold))
            .pulsing(to: 0.3, every: 1.4)
    }
}

struct Pill: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 13)
        .frame(height: 32)
        .surface(RoundedRectangle(cornerRadius: 9, style: .continuous), radius: 8, y: 3)
    }
}

struct WindowShape<Outline: ShapeStyle>: View {
    enum Lines {
        case none, still, reading
    }

    var text = Lines.none
    let outline: Outline
    var hasBar = false
    var isExtended = false

    private let lines: [CGFloat] = [188, 262, 224, 150]

    var body: some View {
        RoundedRectangle(cornerRadius: 16)
            .strokeBorder(outline, lineWidth: 2)
            .frame(width: 352, height: 220)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    if hasBar {
                        bar
                    }
                    if text != .none {
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(hasBar ? Array(lines.dropLast()) : lines, id: \.self) { width in
                                Capsule()
                                    .fill(.secondary.opacity(0.35))
                                    .frame(width: width, height: 10)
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
                        .padding(.top, hasBar ? 34 : 50)
                        .padding(.leading, 36)
                    }
                }
            }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(.secondary.opacity(0.35))
                        .frame(width: 9, height: 9)
                }
                Capsule()
                    .fill(.secondary.opacity(0.2))
                    .frame(height: 14)
                    .padding(.leading, 10)
                Image(systemName: isExtended ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isExtended ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary.opacity(0.5)))
            }
            .padding(.horizontal, 18)
            .frame(height: 42)
            Rectangle()
                .fill(.secondary.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 2)
        }
        .frame(width: 352)
    }
}

private struct NotchScene: View {
    let symbol: String
    let keys: HotKey
    let typed: String?
    let isDone: Bool
    let examples: [String]

    private static let shape = UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26, style: .continuous)

    var body: some View {
        ZStack(alignment: .top) {
            Keys(text: keys.spacedLabel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 110)
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 10) {
                    Image(systemName: isDone ? "checkmark" : symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isDone ? Palette.good : .white.opacity(0.55))
                        .frame(width: 20)
                    if let typed {
                        Text(typed)
                    } else {
                        Typing(examples: examples)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                ForEach([236, 176] as [CGFloat], id: \.self) { width in
                    Capsule()
                        .fill(.white.opacity(0.14))
                        .frame(width: width, height: 9)
                        .padding(.leading, 30)
                }
            }
            .padding(EdgeInsets(top: 26, leading: 24, bottom: 28, trailing: 24))
            .frame(width: 360)
            .background(.black, in: Self.shape)
            .overlay(Self.shape.strokeBorder(.white.opacity(0.1)))
            .animation(.easeOut(duration: 0.2), value: isDone)
        }
    }
}

private struct TerminalScene: View {
    let isOn: Bool

    private static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(.white.opacity(0.22))
                        .frame(width: 9, height: 9)
                }
            }
            .padding(.bottom, 30)
            HStack(spacing: 10) {
                Text(">")
                    .foregroundStyle(.white.opacity(0.45))
                Typing(examples: ["find my notes about Ben", "what did that article say?", "save this plan to River"])
            }
            .font(.system(size: 16, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.bottom, 24)
            VStack(alignment: .leading, spacing: 15) {
                ForEach([262, 224, 150] as [CGFloat], id: \.self) { width in
                    Capsule()
                        .fill(.white.opacity(0.14))
                        .frame(width: width, height: 9)
                }
            }
            .padding(.leading, 20)
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 0, trailing: 20))
        .frame(width: 380, height: 230, alignment: .topLeading)
        .background(.black, in: Self.shape)
        .overlay(Self.shape.strokeBorder(.white.opacity(0.1)))
        .overlay(alignment: .bottom) {
            if isOn {
                Pill(symbol: "checkmark", title: "Turned on")
                    .offset(y: 16)
                    .transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: isOn)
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
