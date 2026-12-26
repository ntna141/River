import RiverDesign
import SwiftUI

extension LibraryModel.Request {
    public var emptyMessage: String {
        if tag != nil {
            "No items with this tag yet."
        } else if origin != nil {
            "Nothing from here yet."
        } else if kind != nil {
            "Nothing here yet."
        } else {
            "No items in your library yet."
        }
    }

    var place: String {
        tag.map { "#\($0)" } ?? origin ?? LibraryTab(kind: kind).rawValue
    }
}

public struct EmptyNotice: View {
    private let request: LibraryModel.Request
    private let alignment: HorizontalAlignment

    public init(_ request: LibraryModel.Request, alignment: HorizontalAlignment = .leading) {
        self.request = request
        self.alignment = alignment
    }

    public var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            Text(request.place)
                .font(.system(size: 28, weight: .bold))
                .kerning(-0.9)
                .foregroundStyle(Palette.ink)
            Text(request.emptyMessage)
                .font(.system(size: 14, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(Palette.gray)
        }
        .allowsHitTesting(false)
    }
}
