import RiverDesign
import SwiftUI

public struct SearchDownloadFacts: View {
    #if os(macOS)
    private static let place = "Runs on this Mac"
    #else
    private static let place = "Runs on this iPhone"
    #endif

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            fact("magnifyingglass", "Finds what you mean", "Search for what you remember, not the exact words.")
            fact("lock", Self.place, "Your library is never sent to a server to be searched.")
            fact("arrow.down.circle", "About 415 MB, once", "Wi-Fi is best. You can go on while it downloads.")
        }
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 22, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.system(size: 14, weight: .medium))
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
