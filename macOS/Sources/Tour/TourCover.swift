import RiverDesign
import RiverHelperLink
import RiverUI
import SwiftUI

struct TourCover: View {
    @Binding var stage: CatchStage
    let tour: CaptureTour
    let trial: CatchTrial
    let chrome: ChromeExtension
    let shortcuts: ShortcutStore
    let request: LibraryRequest
    let comeBack: @MainActor () -> Void

    private static let cardRadius: CGFloat = 14
    private static let roomBelow: CGFloat = 190

    @State private var hasWaited = false

    var body: some View {
        ZStack {
            GeometryReader { space in
                let target = target(in: space.frame(in: .global))
                let words = words(in: space.frame(in: .global))
                ZStack(alignment: .topLeading) {
                    shade(around: target)
                    if let target, let item = tour.item {
                        Button { request.ask(.open(item)) } label: {
                            TourRing(radius: Self.cardRadius)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open your screenshot")
                        .frame(width: target.width, height: target.height)
                        .offset(x: target.minX, y: target.minY)
                    }
                    if tour.step != .capture, !tour.isItemOpen, tour.step != .editor || words != nil || hasWaited {
                        TipPlacement(target: words ?? target, edges: edges(around: words, in: space.size), rest: isOverPage ? UnitPoint(x: 0.5, y: 0.86) : .center) {
                            tip
                        }
                        .id(tour.step)
                        .transition(.opacity)
                    }
                }
            }
            .ignoresSafeArea()
            if tour.step == .capture {
                OnboardingPanel(size: CatchOnboarding.size) { capture }
                    .transition(.opacity)
            }
        }
        .background(KeyboardHold())
        .animation(.easeOut(duration: 0.2), value: tour.step)
        .animation(.easeOut(duration: 0.2), value: tour.isItemOpen)
        .task(id: tour.step) {
            hasWaited = false
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                hasWaited = true
            }
        }
        .onChange(of: tour.item) { _, item in
            guard item != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                comeBack()
            }
        }
    }

    private var isOverPage: Bool { tour.step == .editor || tour.step == .made }

    private func target(in frame: CGRect) -> CGRect? {
        guard tour.step == .open, let place = tour.place else { return nil }
        return place.offsetBy(dx: -frame.minX, dy: -frame.minY).insetBy(dx: -4, dy: -4)
    }

    private func words(in frame: CGRect) -> CGRect? {
        guard tour.step == .editor, !tour.isItemOpen, let words = tour.words else { return nil }
        return words.offsetBy(dx: -frame.minX, dy: -frame.minY).insetBy(dx: -10, dy: -6)
    }

    private func edges(around words: CGRect?, in size: CGSize) -> [Edge] {
        guard let words else { return [.trailing, .leading, .bottom, .top] }
        return words.maxY + Self.roomBelow < size.height ? [.bottom] : [.top]
    }

    private func shade(around target: CGRect?) -> some View {
        Shade(hole: target, radius: Self.cardRadius)
            .fill(.black.opacity(isOverPage ? 0 : 0.28), style: FillStyle(eoFill: true))
            .contentShape(.rect)
            .onTapGesture {}
            .accessibilityHidden(true)
    }

    private var capture: some View {
        HStack(spacing: 0) {
            RegionScene(isDone: tour.hasCaptured, tint: CatchVisual.red)
                .scaleEffect(1.3)
                .frame(width: 592)
                .frame(maxHeight: .infinity)
                .background(Color.primary.opacity(0.04))
                .clipped()
                .accessibilityHidden(true)
            Card(title: "Select", step: CatchStage.tour.progress) {
                EmptyView()
            } status: {
                VStack(alignment: .leading, spacing: 20) {
                    Steps(rows: [
                        Step(press, isDone: tour.isSelecting && tour.hasText != false),
                        Step(Text("Drag over some text"), isDone: tour.hasCaptured),
                    ])
                    if let note {
                        Text(note)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    if chrome.hasBrowser, !tour.hasCaptured {
                        Button("Open an example", systemImage: "arrow.up.right") { chrome.open(ChromeExtension.example) }
                            .buttonStyle(.raised)
                    }
                    if !tour.hasCaptured {
                        ShortcutRecorder(shortcuts: shortcuts, target: .region, title: "Change shortcut")
                    }
                }
            } footer: {
                back {
                    trial.passed.insert(.page)
                    stage = .page
                }
                .padding(.leading, -8)
                Spacer()
                if trial.passed.contains(.tour) {
                    Button("Continue") { stage = CatchStage.tour.following }
                        .buttonStyle(.raised)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(EdgeInsets(top: 36, leading: 32, bottom: 28, trailing: 32))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: CatchOnboarding.size.width, height: CatchOnboarding.size.height)
    }

    @ViewBuilder private var tip: some View {
        switch tour.step {
        case .off, .capture:
            EmptyView()
        case .open:
            TourTip("Open your screenshot", footer: {
                back(action: tour.restart)
            })
        case .editor:
            TourTip(
                "Edit your note here",
                footer: {
                    back(action: tour.leaveEditor)
                    Spacer()
                    Button("Next", action: tour.sawEditor)
                        .buttonStyle(.raised)
                        .keyboardShortcut(.defaultAction)
                }
            )
        case .made:
            TourTip(
                "Your new note",
                footer: {
                    back(action: tour.restart)
                    Spacer()
                    Button("Continue") { stage = CatchStage.tour.following }
                        .buttonStyle(.raised)
                        .keyboardShortcut(.defaultAction)
                }
            )
        }
    }

    private var note: String? {
        guard tour.item != nil else { return nil }
        return tour.hasText == false ? "No text found. Try again." : "Reading the text…"
    }

    private var press: Text {
        let hotKey = shortcuts[.region]
        guard let doubled = hotKey.doubled else { return Text("Press \(bold(hotKey.label))") }
        return Text("Hold \(bold(hotKey.modifiers.subtracting(doubled).symbols)), tap \(bold(doubled.symbols + doubled.symbols))")
    }

    private func bold(_ text: String) -> Text {
        Text(text).foregroundStyle(.primary)
    }

    private func back(action: @escaping () -> Void) -> some View {
        Button("Back", action: action)
            .buttonStyle(.quiet)
            .keyboardShortcut("[", modifiers: .command)
            .help("Back (⌘[)")
    }
}

private struct Shade: Shape {
    let hole: CGRect?
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if let hole {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        }
        return path
    }
}

struct CaptureTourTips: View {
    let tour: CaptureTour
    let controls: [CaptureControl: Anchor<CGRect>]
    let hasNotes: Bool
    let showsText: Bool

    private var control: CaptureControl {
        if !tour.hasSeenEditor {
            hasNotes ? .editor : .notes
        } else if showsText {
            .note
        } else {
            .text
        }
    }

    private func top(of target: CGRect) -> CGRect {
        CGRect(x: target.minX, y: target.minY, width: target.width, height: min(target.height, 80))
    }

    private var margin: CGFloat { control == .notes ? 8 : 3 }

    var body: some View {
        GeometryReader { space in
            if let anchor = controls[control] {
                let target = space[anchor].insetBy(dx: -margin, dy: -margin)
                TourRing(radius: 10)
                    .frame(width: target.width, height: target.height)
                    .offset(x: target.minX, y: target.minY)
                    .allowsHitTesting(false)
                TipPlacement(target: control == .notes ? top(of: target) : target, edges: control == .notes ? [.leading] : [.top, .leading], rest: .center) {
                    tip
                }
                .id(control)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: control)
    }

    @ViewBuilder private var tip: some View {
        switch control {
        case .notes:
            TourTip("Write a note")
        case .editor:
            TourTip("Open it full page")
        case .text:
            TourTip("See the text")
        case .note:
            TourTip("Make it a note")
        }
    }
}
