import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI
import UIKit

struct SharingTips: View {
    private enum Page {
        case pin, save
    }

    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.pin
    @State private var isTrying = false
    @State private var hasTried = false

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: page == .pin ? "Put River first" : "Save to River", close: { dismiss() })
            Group {
                switch page {
                case .pin:
                    TipDemo(
                        steps: [
                            Text("Scroll the apps to the end, then tap **More**"),
                            Text("Tap **Edit**, then **+** next to River"),
                            Text("Drag **River** above any other favorites"),
                            Text("Tap \(Self.doneName)"),
                        ],
                        isPaused: isTrying
                    ) { (beat: PinBeat) in
                        PinScene(beat: beat)
                    }
                case .save:
                    TipDemo(
                        steps: [
                            Text("Tap **Share** \(Image(systemName: "square.and.arrow.up")) in any app"),
                            Text("Tap **River**"),
                            Text("Add a note or tags, then tap **Save**"),
                        ],
                        isPaused: isTrying
                    ) { (beat: SaveBeat) in
                        SaveScene(beat: beat)
                    }
                }
            }
            .transition(.crossfade)
            VStack(spacing: 4) {
                if hasTried {
                    Button(advanceTitle, action: advance)
                        .buttonStyle(WideButtonStyle(tone: .filled))
                    Button("Try again", action: tryIt)
                        .buttonStyle(WideButtonStyle(tone: .plain))
                } else {
                    Button("Try it", systemImage: "square.and.arrow.up", action: tryIt)
                        .buttonStyle(WideButtonStyle(tone: .filled))
                    Button(advanceTitle, action: advance)
                        .buttonStyle(WideButtonStyle(tone: .plain))
                }
            }
            .disabled(isTrying)
            .padding(EdgeInsets(top: 12, leading: 24, bottom: 4, trailing: 24))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
    }

    private var advanceTitle: String { page == .pin ? "Next" : "Done" }

    private static var doneName: Text {
        if #available(iOS 26.0, *) {
            Text("the checkmark \(Image(systemName: "checkmark.circle.fill"))")
        } else {
            Text("**Done**")
        }
    }

    private func advance() {
        guard page == .pin else { return dismiss() }
        withAnimation(.bar) {
            page = .save
            hasTried = false
        }
    }

    private func tryIt() {
        guard let link = URL(string: "https://abstractions.sh/river"),
              var presenter = UIApplication.shared.connectedScenes
              .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController })
              .first
        else { return }
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        let share = UIActivityViewController(activityItems: [link], applicationActivities: nil)
        share.completionWithItemsHandler = { _, _, _, _ in
            isTrying = false
            hasTried = true
        }
        share.popoverPresentationController?.sourceView = presenter.view
        share.popoverPresentationController?.sourceRect = CGRect(
            x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 80, width: 1, height: 1
        )
        isTrying = true
        presenter.present(share, animated: true)
    }
}
