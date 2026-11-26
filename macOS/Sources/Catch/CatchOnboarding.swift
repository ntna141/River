import RiverMacKit
import SwiftUI

enum CatchStage: String {
    case intro, read, capture, ready, later, finished, skipped

    var isOpen: Bool { self != .finished && self != .skipped }
}

struct CatchOnboarding: View {
    @Binding var stage: CatchStage
    @State private var permissions = Permissions()

    var body: some View {
        HStack(spacing: 0) {
            CatchVisual(stage: stage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.04))
            card
                .padding(EdgeInsets(top: 28, leading: 28, bottom: 22, trailing: 28))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(stage)
                .transition(.opacity)
        }
        .frame(width: 540, height: 320)
        .animation(.easeOut(duration: 0.3), value: stage)
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private var card: some View {
        switch stage {
        case .intro:
            Card(title: "Catch") {
                Text("Press \(key) in any app to catch \(bold("the window and its text")) in River.")
            } footer: {
                Button("Not now") { stage = .later }.buttonStyle(.quiet)
                Spacer()
                Button("Set up") { stage = .read }.buttonStyle(.pill).keyboardShortcut(.defaultAction)
            }
        case .read:
            Card(title: "Read", step: "1/2") {
                Text("River needs \(bold("Accessibility")) to read the text in the window.")
            } status: {
                status(for: .accessibility)
            } footer: {
                Button("Later") { stage = .later }.buttonStyle(.quiet)
                Spacer()
                Button("Continue") { stage = .capture }
                    .buttonStyle(.pill)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!permissions.accessibility)
            }
        case .capture:
            Card(title: "Capture", step: "2/2") {
                Text("River needs \(bold("Screen Recording")) to take the picture.")
            } status: {
                status(for: .screenRecording)
            } footer: {
                Button("Later") { stage = .later }.buttonStyle(.quiet)
                Spacer()
                Button("Continue") { stage = .ready }
                    .buttonStyle(.pill)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!permissions.screenRecording)
            }
        case .ready, .finished:
            Card(title: "Ready") {
                Text("Press \(key) on any window.")
            } footer: {
                Spacer()
                Button("Done") { stage = .finished }.buttonStyle(.pill).keyboardShortcut(.defaultAction)
            }
        case .later, .skipped:
            Card(title: "Later") {
                Text("Turn on Catch any time in \(bold("Settings")).")
            } footer: {
                Button("Back") { stage = .intro }.buttonStyle(.quiet)
                Spacer()
                Button("Close") { stage = .skipped }.buttonStyle(.pill).keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private func status(for kind: Permissions.Kind) -> some View {
        if permissions.isGranted(kind) {
            Text("Allowed").foregroundStyle(.secondary)
        } else if kind == .screenRecording, permissions.requested.contains(kind) {
            HStack(spacing: 16) {
                Button("Reopen River", action: relaunch).buttonStyle(.pill)
                Button("Open Settings") { permissions.openSettings(for: kind) }.buttonStyle(.quiet)
            }
        } else {
            Button("Allow") { permissions.request(kind) }.buttonStyle(.pill)
        }
    }

    private var key: Text { bold("⇧⌘") }

    private func bold(_ text: String) -> Text {
        Text(text).foregroundStyle(.primary)
    }
}

private struct Card<Message: View, Status: View, Footer: View>: View {
    let title: String
    var step: String?
    @ViewBuilder let message: Message
    @ViewBuilder let status: Status
    @ViewBuilder let footer: Footer

    init(
        title: String, step: String? = nil,
        @ViewBuilder message: () -> Message,
        @ViewBuilder status: () -> Status = { EmptyView() },
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.step = step
        self.message = message()
        self.status = status()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 32, weight: .bold))
                    .kerning(-1.1)
                Spacer()
                if let step {
                    Text(step)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            message
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            status
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 18)
            Spacer(minLength: 0)
            HStack { footer }
        }
    }
}

private struct CatchVisual: View {
    let stage: CatchStage

    var body: some View {
        ZStack {
            switch stage {
            case .read:
                WindowShape(reading: true, outline: .secondary.opacity(0.35))
            case .capture:
                WindowShape(reading: false, outline: Color(red: 0.93, green: 0.35, blue: 0.29))
                    .phaseAnimator([0.35, 1]) { view, opacity in
                        view.opacity(opacity)
                    } animation: { _ in .easeInOut(duration: 1.2) }
            default:
                Text("⇧ ⌘")
                    .font(.system(size: 32, weight: .semibold))
                    .phaseAnimator([1, 0.3]) { view, opacity in
                        view.opacity(opacity)
                    } animation: { _ in .easeInOut(duration: 1.4) }
            }
        }
        .transition(.opacity)
        .id(stage == .read || stage == .capture ? stage : .intro)
    }
}

private struct WindowShape<Outline: ShapeStyle>: View {
    let reading: Bool
    let outline: Outline

    private let lines: [CGFloat] = [80, 110, 95, 64]

    var body: some View {
        RoundedRectangle(cornerRadius: 11)
            .strokeBorder(outline, lineWidth: 2)
            .frame(width: 150, height: 104)
            .overlay(alignment: .topLeading) {
                if reading {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(lines, id: \.self) { width in
                            Capsule()
                                .fill(.secondary.opacity(0.35))
                                .frame(width: width, height: 5)
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(.primary)
                                        .phaseAnimator([0, 1]) { view, fill in
                                            view.frame(width: width * fill)
                                        } animation: { _ in .easeInOut(duration: 1.5) }
                                }
                        }
                    }
                    .padding(.top, 20)
                    .padding(.leading, 16)
                }
            }
    }
}

private struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(isEnabled ? 1 : 0.15), in: .rect(cornerRadius: 9))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    fileprivate static var pill: PillButtonStyle { PillButtonStyle() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    fileprivate static var quiet: QuietButtonStyle { QuietButtonStyle() }
}
