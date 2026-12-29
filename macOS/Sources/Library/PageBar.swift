import RiverDesign
import RiverMacCapture
import RiverPanes
import SwiftUI

struct PageBar<Trail: View, Tools: View>: View {
    let chrome: ArticleView.Chrome
    let width: CGFloat
    let gutter: CGFloat
    let column: CGFloat
    let isKey: Bool
    let isEscapeOn: Bool
    let moveToSide: (() -> Void)?
    let closeHelp: String
    @ViewBuilder let trail: Trail
    @ViewBuilder let tools: Tools
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing

    var body: some View {
        switch chrome {
        case .detail(let back, _, let pane):
            DetailBar(close: back, isEscapeOn: isEscapeOn, isBackOn: isKey, horizontalPadding: gutter, trailingPadding: trailing) {
                trail
            } actions: {
                tools
                if let pane {
                    PaneControls(buttons: pane, closeHelp: "Close this pane")
                } else if let moveToSide {
                    SplitButton(isOn: false, action: moveToSide)
                        .keyboardShortcut(isKey ? KeyboardShortcut("\\") : nil)
                }
            }
        case .beside(let pane, let showLibrary):
            besideBar(pane, showLibrary: showLibrary)
        }
    }

    private var trailing: CGFloat {
        chrome.pane?.corner?.inset ?? gutter
    }

    private var styledTrail: some View {
        trail
            .font(.system(size: 12))
            .foregroundStyle(Palette.gray)
            .lineLimit(1)
    }

    @ViewBuilder private func besideBar(_ pane: PaneButtons, showLibrary: (() -> Void)?) -> some View {
        if showLibrary != nil || column == .infinity {
            HStack(spacing: 8) {
                if let showLibrary, librarySide == .leading {
                    libraryButton(showLibrary)
                }
                styledTrail
                    .padding(.leading, showLibrary != nil && librarySide == .leading ? 5 : 0)
                Spacer(minLength: 12)
                tools
                if let showLibrary, librarySide == .trailing {
                    libraryButton(showLibrary)
                }
                PaneControls(buttons: pane, closeHelp: closeHelp)
            }
            .padding(EdgeInsets(top: 16, leading: gutter, bottom: 12, trailing: trailing))
        } else {
            let spare = max(0, (width - gutter - trailing - column) / 2)
            styledTrail
                .padding(.trailing, max(0, pane.width + 12 - spare))
                .frame(maxWidth: column, minHeight: Control.height, alignment: .leading)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    HStack(spacing: 8) {
                        tools
                        PaneControls(buttons: pane, closeHelp: closeHelp)
                    }
                }
                .padding(EdgeInsets(top: 16, leading: gutter, bottom: 12, trailing: trailing))
        }
    }

    private func libraryButton(_ showLibrary: @escaping () -> Void) -> some View {
        Button("Library", systemImage: librarySide.sidebarSymbol, action: showLibrary)
            .buttonStyle(.soft)
            .help("Show library")
    }
}
