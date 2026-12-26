import RiverDesign
import SwiftUI

public struct LoadFailure: View {
    private let failure: String

    public init(_ failure: String) {
        self.failure = failure
    }

    public var body: some View {
        Label("River could not read the library. \(failure)", systemImage: "exclamationmark.triangle")
            .font(Toolbar.strong)
            .foregroundStyle(Palette.ink)
            .lineLimit(3)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .floating()
    }
}
