import RiverDesign
import RiverHelperLink
import RiverUI
import SwiftUI

struct TourCover: View {
    @Binding var stage: CatchStage
    let tour: CaptureTour
    let trial: CatchTrial
    let chrome: ChromeExtension
    let front: FrontApp
    let shortcuts: ShortcutStore
    let request: LibraryRequest
    let comeBack: @MainActor () -> Void

    private static let cardRadius: CGFloat = 14

    var body: some View {
        ZStack {
            GeometryReader { space in
                let frame = space.frame(in: .global)
                let target = target(in: frame)
                ZStack(alignment: .topLeading) {
                    if tour.writing != nil {
                        shade(around: tour.page?.offsetBy(dx: -frame.minX, dy: -frame.minY), radius: 0)
                    } else {
                        shade(around: target, radius: Self.cardRadius)
                    }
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
                    if !tour.isItemOpen {
                        TipSpot(target: target, edges: [.trailing, .leading, .bottom, .top], rest: UnitPoint(x: 0.5, y: 0.86)) {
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
        .background {
            if tour.writing == nil {
                KeyboardHold()
            }
        }
        .animation(.easeOut(duration: 0.2), value: tour.step)
        .animation(.easeOut(duration: 0.2), value: tour.isItemOpen)
        .onChange(of: tour.item) { _, item in
            guard let item else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                guard tour.item == item, !(front.app == .chrome && tour.hasText == false) else { return }
                comeBack()
            }
        }
    }

    private func target(in frame: CGRect) -> CGRect? {
        guard tour.step == .open, let place = tour.place else { return nil }
        return place.offsetBy(dx: -frame.minX, dy: -frame.minY).insetBy(dx: -4, dy: -4)
    }

    private func shade(around target: CGRect?, radius: CGFloat) -> some View {
        let shape = Shade(hole: target, radius: radius)
        return shape
            .fill(.black.opacity(tour.writing != nil ? 0 : 0.28), style: FillStyle(eoFill: true))
            .contentShape(shape, eoFill: true)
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
            TourTip("Open your screenshot") {
                Button("Back", action: tour.back)
                    .buttonStyle(TipButtonStyle(isQuiet: true))
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back (⌘[)")
            }
        case .made:
            TourTip("Useful if you need to get a recipe, address, or quote out of a screenshot") {
                Button("Continue") { stage = CatchStage.tour.following }.buttonStyle(TipButtonStyle())
            }
        }
    }

    private var note: String? {
        guard tour.item != nil else { return nil }
        return tour.hasText == false ? "No text found. Try again." : "Reading the text…"
    }

    private var press: Text {
        let hotKey = shortcuts[.region]
        guard let (held, tapped, name) = hotKey.doubleTap else { return Text("Press \(bold(hotKey.label))") }
        return Text("Hold \(bold(held)), tap \(name) \(bold(tapped)) twice (\(bold(tapped + tapped)))")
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
        if let hole, radius == 0 {
            path.addRect(hole)
        } else if let hole {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        }
        return path
    }
}

struct CaptureTourTips: View {
    let controls: [CaptureControl: Anchor<CGRect>]
    let hasNotes: Bool
    let showsText: Bool

    private var control: CaptureControl {
        if !hasNotes {
            .notes
        } else if showsText {
            .note
        } else {
            .text
        }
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
                TipSpot(target: control == .notes ? top(of: target) : target, edges: control == .notes ? [.leading] : [.top, .leading], rest: .center) {
                    TourTip(words)
                }
                .allowsHitTesting(false)
                .id(control)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: control)
    }

    private func top(of target: CGRect) -> CGRect {
        CGRect(x: target.minX, y: target.minY, width: target.width, height: min(target.height, 80))
    }

    private var words: String {
        switch control {
        case .notes: "Write a note"
        case .text: "Click here to view the text captured in the screenshot"
        case .note: "Turn the text found on the website into a note"
        }
    }
}
