import RiverCore
import RiverKit
import SwiftUI
import UIKit

struct SharingTips: View {
    static let seenKey = "sharingTipsSeen"

    private enum Page {
        case pin, save
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @AppStorage(SharingTips.seenKey) private var hasSeen = false
    @State private var page = Page.pin
    @State private var progress: CGFloat = 0
    @State private var isTrying = false
    @State private var hasTried = false

    private var isLocked: Bool { !hasSeen && !isVoiceOverOn }

    var body: some View {
        VStack(spacing: 0) {
            header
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
                        isPaused: isTrying,
                        finish: { withAnimation(.bar) { hasSeen = true } }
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
                    Button(page == .pin ? "Next" : "Done", action: advance)
                        .buttonStyle(WideButtonStyle(tone: .filled))
                    Button("Try again", action: tryIt)
                        .buttonStyle(WideButtonStyle(tone: .plain))
                } else {
                    Button("Try it", systemImage: "square.and.arrow.up", action: tryIt)
                        .buttonStyle(WideButtonStyle(tone: .filled))
                        .background {
                            if isLocked {
                                Toolbar.shape
                                    .fill(Palette.chip)
                                    .mask(alignment: .leading) {
                                        Rectangle().scaleEffect(x: progress, anchor: .leading)
                                    }
                            }
                        }
                    Button(page == .pin ? "Later" : "Done", action: advance)
                        .buttonStyle(WideButtonStyle(tone: .plain))
                }
            }
            .disabled(isTrying || isLocked)
            .padding(EdgeInsets(top: 12, leading: 24, bottom: 4, trailing: 24))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .interactiveDismissDisabled(isLocked)
        .onAppear {
            withAnimation(.linear(duration: PinBeat.secondsToFinish)) { progress = 1 }
        }
        .onDisappear { hasSeen = true }
    }

    @ViewBuilder private var header: some View {
        let title = page == .pin ? "Put River first" : "Save to River"
        if isLocked {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .kerning(-0.3)
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, minHeight: Control.height, alignment: .leading)
                .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 24))
        } else {
            SheetHeader(title: title, close: { dismiss() })
        }
    }

    private static var doneName: Text {
        if #available(iOS 26.0, *) {
            Text("the checkmark \(Image(systemName: "checkmark.circle.fill"))")
        } else {
            Text("**Done**")
        }
    }

    private func advance() {
        switch page {
        case .pin:
            withAnimation(.bar) {
                page = .save
                hasTried = false
            }
        case .save:
            dismiss()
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
