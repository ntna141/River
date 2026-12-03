import RiverCore
import SwiftUI

struct SourceApp: View {
    let name: String
    let link: URL?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let link {
                Button {
                    openURL(link)
                } label: {
                    SourceAppBadge(name: name, opens: true)
                }
                .buttonStyle(.plain)
            } else {
                SourceAppBadge(name: name, opens: false)
            }
        }
        .fixedSize()
    }
}
