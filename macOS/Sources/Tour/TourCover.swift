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
            if tour.step == .open, !tour.isItemOpen {
                Button("Back", action: tour.back)
                    .keyboardShortcut("[", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeOut(duration: 0.2), value: tour.step)
        .animation(.easeOut(duration: 0.2), value: tour.isItemOpen)
        .onChange(of: tour.isFinished) { _, isFinished in
            if isFinished {
                stage = CatchStage.tour.following
            }
        }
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

    private var note: String? {
        guard tour.item != nil else { return nil }
        return tour.hasText == false ? "No text found. Try again." : "Reading the text…"
    }

    private var press: Text {
        let hotKey = shortcuts[.region]
        guard let (held, tapped) = hotKey.doubleTap else { return Text("Press \(bold(hotKey.label))") }
        return Text("Hold \(bold(held)), tap \(bold(tapped))")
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

struct CaptureTourRing: View {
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

    private var margin: CGFloat { control == .notes ? 8 : 3 }

    var body: some View {
        GeometryReader { space in
            if let anchor = controls[control] {
                let target = space[anchor].insetBy(dx: -margin, dy: -margin)
                TourRing(radius: 10)
                    .frame(width: target.width, height: target.height)
                    .offset(x: target.minX, y: target.minY)
                    .allowsHitTesting(false)
                    .id(control)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: control)
        .onChange(of: control, initial: true) { _, control in
            tour.control = control
        }
    }
}
