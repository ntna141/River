import RiverDesign
import RiverMacCapture
import RiverPanes
import SwiftUI

struct PaneButtons {
    struct Corner {
        let inset: CGFloat
        let unsplit: () -> Void
    }

    let close: (() -> Void)?
    let corner: Corner?

    var width: CGFloat {
        let count: CGFloat = 1 + (close == nil ? 0 : 1) + (corner == nil ? 0 : 1)
        return count * Control.height + (count - 1) * PaneControls.spacing
    }
}

struct PaneControls: View {
    static let spacing: CGFloat = 8

    let buttons: PaneButtons
    let closeHelp: String

    var body: some View {
        HStack(spacing: Self.spacing) {
            PaneGrip()
            if let close = buttons.close {
                Button("Close", systemImage: "xmark", action: close)
                    .buttonStyle(.icon)
                    .help(closeHelp)
            }
            if let corner = buttons.corner {
                SplitButton(isOn: true, action: corner.unsplit)
            }
        }
    }
}

struct SplitButton: View {
    let isOn: Bool
    let action: () -> Void
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing

    var body: some View {
        Button(isOn ? "Close split" : "Open library beside", systemImage: librarySide.panelSymbol, action: action)
            .buttonStyle(.icon(isOn: isOn))
            .help(isOn ? "Close the split (⌘\\)" : "Open library on the \(librarySide.title.lowercased()) (⌘\\)")
    }
}
