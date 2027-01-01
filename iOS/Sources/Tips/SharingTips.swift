import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI
import UIKit

struct SharingTips: View {
    private enum Page {
        case download, links, pin

        var title: String {
            switch self {
            case .download: "Set up search"
            case .links: "Share to River"
            case .pin: "Put River first"
            }
        }
    }

    static let seenKey = "sharingTipsSeen"
    static let downloadKey = "searchDownloadStarted"

    private let startDownload: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page
    @State private var isTrying = false
    @State private var hasTried = false

    init(startDownload: (() -> Void)? = nil) {
        self.startDownload = startDownload
        _page = State(initialValue: startDownload == nil ? .links : .download)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: page.title, close: page == .download ? nil : { dismiss() })
            Group {
                switch page {
                case .download:
                    VStack(spacing: 0) {
                        Text("On device embedding model powers smart semantic search")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 88, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .frame(maxHeight: .infinity)
                            .accessibilityHidden(true)
                    }
                    .padding(EdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 24))
                case .links:
                    VStack(spacing: 16) {
                        Text("**Sharing** sends a page to another app.")
                            .font(.system(size: 15))
                            .foregroundStyle(Palette.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)
                        TipDemo(
                            steps: [
                                Text("Tap **Share** \(Image(systemName: "square.and.arrow.up")) on a page you want to keep"),
                                Text("Tap **River**, then **Save**"),
                                Text("Open **River** and tap the page you saved"),
                                Text("See its **preview** and any **text** River could read"),
                            ],
                            isPaused: reduceMotion, startAt: reduceMotion ? .text : .page
                        ) { (beat: LinkBeat) in
                            LinkScene(beat: beat)
                        }
                    }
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
                }
            }
            .transition(.crossfade)
            VStack(spacing: 4) {
                if page != .pin {
                    Button(advanceTitle, action: advance)
                        .buttonStyle(WideButtonStyle(tone: .filled))
                } else if hasTried {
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
        .interactiveDismissDisabled(page == .download)
    }

    private var advanceTitle: String {
        switch page {
        case .download: "Download"
        case .links: "Next"
        case .pin: "Done"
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
        case .download:
            startDownload?()
            withAnimation(.bar) { page = .links }
        case .links:
            withAnimation(.bar) { page = .pin }
        case .pin:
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
