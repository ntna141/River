import RiverLibrary
import SwiftUI

public struct ModelStatus: View {
    private let river: River

    public init(river: River) {
        self.river = river
    }

    public var body: some View {
        Group {
            switch river.model {
            case .idle, .loading:
                ProgressView("Preparing search")
                    .progressViewStyle(.linear)
            case .downloading(let fraction):
                ProgressView("Downloading the search model", value: fraction)
            case .ready:
                EmptyView()
            case .failed(let reason):
                VStack(alignment: .leading) {
                    Text("Search by meaning is unavailable")
                    Text(reason)
                        .foregroundStyle(.secondary)
                    Button("Try Again") {
                        Task { await river.prepareModel() }
                    }
                }
            }
        }
        .font(.callout)
        .padding()
    }
}
